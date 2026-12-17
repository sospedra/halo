import AppKit

/// One accessibility element as an assistive app reads it, through the Objective-C methods of NSAccessibility.
/// SwiftUI's elements answer those methods without a Swift conformance, so each read checks the selector first.
@MainActor struct AXItem {
    let object: NSObject
    let path: String

    init?(_ any: Any, path: String) {
        guard let object = any as? NSObject, object.responds(to: NSSelectorFromString("accessibilityFrame")) else { return nil }
        self.object = object
        self.path = path
    }

    private var protocolView: NSAccessibilityProtocol { unsafeBitCast(object, to: NSAccessibilityProtocol.self) }

    private func read<T>(_ selector: String, _ body: (NSAccessibilityProtocol) -> T?) -> T? {
        object.responds(to: NSSelectorFromString(selector)) ? body(protocolView) : nil
    }

    var role: String? { read("accessibilityRole") { $0.accessibilityRole()?.rawValue } }
    var label: String? { read("accessibilityLabel") { $0.accessibilityLabel() } }
    var title: String? { read("accessibilityTitle") { $0.accessibilityTitle() } }
    var help: String? { read("accessibilityHelp") { $0.accessibilityHelp() } }
    var value: String? { read("accessibilityValue") { $0.accessibilityValue().map { "\($0)" } } }
    var isElement: Bool { read("isAccessibilityElement") { $0.isAccessibilityElement() } ?? false }
    var isSelected: Bool { read("isAccessibilitySelected") { $0.isAccessibilitySelected() } ?? false }
    var isHidden: Bool { read("isAccessibilityHidden") { $0.isAccessibilityHidden() } ?? false }

    /// The frame on screen, with the origin at the bottom left of the main screen.
    var frame: CGRect { unsafeBitCast(object, to: NSAccessibilityElementProtocol.self).accessibilityFrame() }

    var children: [AXItem] {
        let all = read("accessibilityChildren") { $0.accessibilityChildren() } ?? []
        return all.enumerated().compactMap { AXItem($1, path: path + "/\($0)") }
    }

    var rotors: [String] {
        (read("accessibilityCustomRotors") { $0.accessibilityCustomRotors() } ?? []).map(\.label)
    }

    var actions: [String] {
        (read("accessibilityCustomActions") { $0.accessibilityCustomActions() } ?? []).map(\.name)
    }

    func press() -> Bool { read("accessibilityPerformPress") { $0.accessibilityPerformPress() } ?? false }

    /// The text attributes of its whole value or label: font sizes and foreground colors, from AXFont and AXForegroundColor.
    var textRuns: [(size: CGFloat?, color: CGColor?)] {
        let text = value ?? label ?? ""
        guard !text.isEmpty else { return [] }
        let range = NSRange(location: 0, length: (text as NSString).length)
        guard let string = read("accessibilityAttributedStringForRange:", { $0.accessibilityAttributedString(for: range) }) else { return [] }
        var runs: [(CGFloat?, CGColor?)] = []
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length)) { attributes, _, _ in
            let font = attributes[NSAttributedString.Key(rawValue: "AXFont")] as? [String: Any]
            let size = (font?["AXFontSize"] as? NSNumber).map { CGFloat($0.doubleValue) }
            let color = attributes[NSAttributedString.Key(rawValue: "AXForegroundColor")].map { $0 as! CGColor }
            runs.append((size, color))
        }
        return runs
    }

    /// The words it reads: label, title, or the value of a text.
    var name: String { [label, title, role == "AXStaticText" ? value : nil].compactMap { $0 }.first { !$0.isEmpty } ?? "" }

    /// Every element under this one, this one first.
    var all: [AXItem] { [self] + children.flatMap(\.all) }

    /// The elements an audit checks: every element, but not the parts inside a control, such as the button
    /// of a search field or the knob of a slider. They take their name and size from their control.
    func audited(controls: Set<String>) -> [AXItem] {
        let inside = controls.contains(role ?? "") ? [] : children.flatMap { $0.audited(controls: controls) }
        return [self] + inside
    }

    var summary: String { "\(path) \(role ?? "-") \"\(name)\"" }
}
