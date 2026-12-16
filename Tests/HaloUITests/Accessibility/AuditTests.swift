import HaloKit
import HaloUI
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
