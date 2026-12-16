import AppKit
import HaloKit
import HaloUI
import SwiftUI
import XCTest

/// The accessibility audit, built as a unit test: Apple's performAccessibilityAudit exists only in XCUITest.
@MainActor final class AuditTests: XCTestCase {
    /// Every screen: every element has a role and a label, every control a hit area of 28 pt or more,
    /// no text is under 11 pt, and text keeps 4.5:1 against the sky behind it.
    /// Findings in folders this work package does not own are listed in Fixtures/3d/audit-waivers.txt
    /// with their fix. A waiver that no longer matches a finding fails the test, so the list only shrinks.
    func test_R17_accessibilityAuditPassesOnEveryScreen() throws {
        var issues: [AuditIssue] = []
        for name in AuditScreens.names {
            let audit = try AuditScreens.audit(name)
            XCTAssertGreaterThan(audit.elements.count, 2, "\(name) shows no element to VoiceOver")
            issues += audit.run()
        }
        let waivers = try AuditWaiver.load()
        let open = issues.filter { issue in !waivers.contains { $0.covers(issue) } }
        let stale = waivers.filter { waiver in !issues.contains { waiver.covers($0) } }
        XCTAssertTrue(open.isEmpty, "\n" + open.map(\.description).joined(separator: "\n"))
        XCTAssertTrue(stale.isEmpty, "fixed, remove the waiver: \(stale)")
    }
}

/// The audit itself: each rule finds its problem on a screen made to break it.
@MainActor final class AuditRuleTests: XCTestCase {
    func test_R17_auditFindsEachKindOfProblem() throws {
        let sky = try XCTUnwrap(DisplayTests.render(Tokens.Sky.base.color, size: CGSize(width: 320, height: 240)))
        let broken = VStack(spacing: 12) {
            Text("Tiny").font(.system(size: 9)).foregroundStyle(.white)
            Text("Dim").font(.system(size: 13)).foregroundStyle(Color(white: 0.25))
            Button("Go") {}.buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(.white)
            Image(nsImage: NSImage(size: NSSize(width: 30, height: 30), flipped: false) { _ in true })
        }
        let audit = ScreenAudit("broken", backdrop: Backdrop(size: CGSize(width: 320, height: 240), sky: sky), content: broken)
        let found = Set(audit.run().map { "\($0.name): \($0.rule)" })
        XCTAssertTrue(found.isSuperset(of: ["Tiny: text size", "Dim: contrast", "Go: hit area", ": label"]), "\(found)")
    }
}
