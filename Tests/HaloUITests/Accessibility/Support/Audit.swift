import AppKit
import HaloKit
import HaloUI
import SwiftUI

/// One finding of the audit: which screen, which element, which rule, and what was measured.
struct AuditIssue: CustomStringConvertible {
    let screen: String
    let role: String
    let name: String
    let rule: String
    let detail: String

    var description: String { "\(screen) | \(role) | \(name) | \(rule) | \(detail)" }
}

/// A finding that the owner of another folder fixes: one line of Fixtures/3d/audit-waivers.txt.
struct AuditWaiver: Equatable {
    let screen: String
    let role: String
    let name: String
    let rule: String

    /// A field that ends in * matches every value that starts with what comes before it, so "settings *" covers each pane.
    func covers(_ issue: AuditIssue) -> Bool {
        Self.matches(screen, issue.screen) && issue.role == role && Self.matches(name, issue.name) && issue.rule == rule
    }

    static func matches(_ pattern: String, _ value: String) -> Bool {
        pattern.hasSuffix("*") ? value.hasPrefix(pattern.dropLast()) : pattern == value
    }

    static func load() throws -> [AuditWaiver] {
        let text = try String(contentsOf: Checkout.fixtures.appending(path: "3d/audit-waivers.txt"), encoding: .utf8)
        return text.split(separator: "\n").filter { !$0.hasPrefix("#") }.compactMap { line in
            let parts = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 4 else { return nil }
            return AuditWaiver(screen: parts[0], role: parts[1], name: parts[2], rule: parts[3])
        }
    }
}

/// The rules of the audit, as § Accessibility and the brief state them.
enum AuditRules {
    static let hitArea = Metrics.hitArea
    static let minimumText = TypeScale.minimum
    static let contrast = AccessibilityMetrics.textContrast
    /// Text sizes and frames carry float noise from the camera and the layout.
    static let tolerance: CGFloat = 0.01
    /// The background of a text is read this far around its frame.
    static let ring: CGFloat = 2

    /// Roles a person acts on: each needs a hit area of 28 pt or more.
    static let actionable: Set<String> = [
        "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXLink",
        "AXSlider", "AXIncrementor", "AXTextField", "AXTextArea", "AXComboBox", "AXDisclosureTriangle",
    ]
    /// Roles that only hold other elements, and read their children's names.
    static let containers: Set<String> = [
        "AXGroup", "AXScrollArea", "AXSplitGroup", "AXLayoutArea", "AXList", "AXOutline", "AXTable",
        "AXRow", "AXColumn", "AXCell", "AXTabGroup", "AXToolbar", "AXOpaqueProviderGroup", "AXRadioGroup",
    ]
    /// Parts AppKit draws inside its own controls, which take their name from the control.
    static let parts: Set<String> = ["AXSplitter", "AXScrollBar", "AXValueIndicator", "AXGrowArea"]
}

/// What lies behind a screen: its size, the sky as the person sees it, and the texts the graph draws itself.
struct Backdrop {
    let size: CGSize
    /// The sky at one pixel per point.
    let sky: CGImage
    /// Texts the scene draws, which SwiftUI does not list.
    var texts: [GraphText] = []
}

/// A screen rendered offscreen in a window, with its accessibility tree walked and checked.
/// It checks that every element has a role and a name, that every control has a hit area of 28 pt or more,
/// that no text is under 11 pt, and that text keeps 4.5:1 against the sky behind it.
@MainActor final class ScreenAudit {
    let name: String
    let window: NSWindow
    let host: NSView
    let backdrop: Backdrop
    private(set) var issues: [AuditIssue] = []
    /// The frames of every text on the screen. The sky behind one text is read away from the others.
    private var textFrames: [CGRect] = []

    init<Content: View>(_ name: String, backdrop: Backdrop, content: Content) {
        Self.enableAccessibility()
        self.name = name
        self.backdrop = backdrop
        let size = backdrop.size
        host = NSHostingView(rootView: content.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        NSApp.appearance = HaloAppearance.appKit  // as the app sets it at launch
        window.appearance = HaloAppearance.appKit
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(Self.settle))
    }

    /// Node cards find their nodes on the first tick of their clock, after the graph view exists.
    static let settle: TimeInterval = 1.2
    /// A busy machine may tick late. A screen waits this long at most for what it must show.
    static let patience: TimeInterval = 8

    /// Runs the main loop until the screen shows what it must, such as the cards of its requests.
    func settle(until shows: ([AXItem]) -> Bool) {
        let end = Date().addingTimeInterval(Self.patience)
        while !shows(elements), Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
    }

    /// SwiftUI builds its accessibility tree only once an assistive app asks. This asks as VoiceOver would.
    static func enableAccessibility() {
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = NSApplication.shared.perform(set, with: NSNumber(value: true), with: "AXEnhancedUserInterface")
    }

    /// Every element the screen shows to VoiceOver.
    var elements: [AXItem] { AXItem(host, path: name)?.all ?? [] }

    @discardableResult
    func run() -> [AuditIssue] {
        let all = AXItem(host, path: name)?.audited(controls: AuditRules.actionable.union(AuditRules.parts)) ?? []
        textFrames = all.filter { $0.role == "AXStaticText" }.map { localFrame($0.frame) } + backdrop.texts.map(\.frame)
        for item in all where !item.isHidden {
            checkDescription(item)
            checkHitArea(item)
            checkText(item)
        }
        for text in backdrop.texts { checkGraphText(text) }
        return issues
    }

    // MARK: - Rules

    private func checkDescription(_ item: AXItem) {
        guard let role = item.role, !role.isEmpty, role != "AXUnknown" else {
            return report(item, "role", "the element has no role")
        }
        guard !AuditRules.parts.contains(role), !AuditRules.containers.contains(role) || item.children.isEmpty else { return }
        if item.name.isEmpty { report(item, "label", "the element has no label") }
    }

    private func checkHitArea(_ item: AXItem) {
        guard let role = item.role, AuditRules.actionable.contains(role) else { return }
        let frame = item.frame
        let least = AuditRules.hitArea - AuditRules.tolerance
        if frame.width < least || frame.height < least {
            report(item, "hit area", "\(Int(frame.width)) by \(Int(frame.height)) pt, under 28 pt")
        }
    }

    private func checkText(_ item: AXItem) {
        guard item.role == "AXStaticText" || item.role == "AXTextField" else { return }
        let frame = localFrame(item.frame)
        for run in item.textRuns {
            if let size = run.size, size < AuditRules.minimumText - AuditRules.tolerance {
                report(item, "text size", "\(size) pt, under 11 pt")
            }
            guard let color = run.color.flatMap(Self.tone) else { continue }
            checkContrast(Subject(role: item.role ?? "", name: item.name), tone: color, frame: frame)
        }
    }

    private func checkGraphText(_ text: GraphText) {
        let subject = Subject(role: "graph text", name: text.text)
        if text.size < AuditRules.minimumText - AuditRules.tolerance {
            report(subject, "text size", "\(text.size) pt, under 11 pt")
        }
        for tone in text.tones { checkContrast(subject, tone: tone, frame: text.frame) }
    }

    private func checkContrast(_ subject: Subject, tone: Tone, frame: CGRect) {
        guard let background = SkySample.brightest(in: backdrop.sky, around: frame, skipping: textFrames) else { return }
        let ratio = Contrast.ratio(tone, on: background)
        if ratio < AuditRules.contrast {
            report(subject, "contrast", String(format: "%.2f:1 against #%06X, under 4.5:1", ratio, background.hex))
        }
    }

    /// What a finding is about: an element's role and the words it reads.
    struct Subject {
        let role: String
        let name: String
    }

    private func report(_ item: AXItem, _ rule: String, _ detail: String) {
        report(Subject(role: item.role ?? "", name: item.name), rule, detail)
    }

    private func report(_ subject: Subject, _ rule: String, _ detail: String) {
        issues.append(AuditIssue(screen: name, role: subject.role, name: subject.name, rule: rule, detail: detail))
    }

    // MARK: - Geometry

    /// A screen frame in the host, in points from the top left.
    func localFrame(_ screen: CGRect) -> CGRect {
        let inWindow = window.convertFromScreen(screen)
        let local = host.convert(inWindow, from: nil)
        return host.isFlipped ? local : CGRect(x: local.minX, y: host.bounds.height - local.maxY, width: local.width, height: local.height)
    }

    static func tone(_ color: CGColor) -> Tone? {
        guard let srgb = color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil),
              let parts = srgb.components, parts.count >= 3 else { return nil }
        return Tone(rgba: SIMD4(Double(parts[0]), Double(parts[1]), Double(parts[2]), Double(parts.count > 3 ? parts[3] : 1)))
    }
}

/// Reads the sky behind a text: the brightest pixel in a thin ring around its frame, away from other text.
enum SkySample {
    static func brightest(in image: CGImage, around frame: CGRect, skipping others: [CGRect]) -> Tone? {
        guard let pixels = Pixels(image) else { return nil }
        let outer = frame.insetBy(dx: -AuditRules.ring, dy: -AuditRules.ring).integral
        let points = Pixels.points(in: outer).filter { point in
            !frame.contains(point) && !others.contains { $0.contains(point) && $0 != frame }
        }
        return points.compactMap { pixels.tone(at: $0) }.max { Contrast.luminance($0) < Contrast.luminance($1) }
    }
}

/// The pixels of an image at one pixel per point, read from the top left.
struct Pixels {
    let width: Int
    let height: Int
    let bytes: [UInt8]

    init?(_ image: CGImage) {
        width = image.width
        height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        self.bytes = bytes
    }

    static func points(in rect: CGRect) -> [CGPoint] {
        stride(from: rect.minY, to: rect.maxY, by: 1).flatMap { y in
            stride(from: rect.minX, to: rect.maxX, by: 1).map { CGPoint(x: $0 + 0.5, y: y + 0.5) }
        }
    }

    func tone(at point: CGPoint) -> Tone? {
        let (x, y) = (Int(point.x), Int(point.y))
        guard (0..<width).contains(x), (0..<height).contains(y) else { return nil }
        let index = (y * width + x) * 4
        return Tone(rgba: SIMD4(Double(bytes[index]), Double(bytes[index + 1]), Double(bytes[index + 2]), 255) / 255)
    }
}
