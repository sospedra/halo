import Foundation
import XCTest

/// R13: install.sh checks the download, the signature, the team and the notarization before Halo.app goes into place,
/// and it replaces only an older copy that is not running.
final class InstallTests: XCTestCase {
    func test_R13_installRefusesAZipWhoseSHA256DiffersFromTheChecksums() throws {
        let rig = try InstallRig()
        try rig.vouch()
        try rig.publish(try rig.makeApp(version: "0.2.0"), checksums: "\(String(repeating: "0", count: 64))  Halo.zip\n")

        let outcome = try rig.run()

        XCTAssertEqual(outcome.status, 1)
        XCTAssertTrue(outcome.output.contains("Halo was not installed: the SHA-256 of Halo.zip is "), outcome.output)
        XCTAssertNil(rig.installedVersion)
    }

    func test_R13_installRefusesAZipTheChecksumsDoNotList() throws {
        let rig = try InstallRig()
        try rig.vouch()
        try rig.publish(try rig.makeApp(version: "0.2.0"), checksums: "\(String(repeating: "a", count: 64))  Halo.dmg\n")

        let outcome = try rig.run()

        XCTAssertEqual(outcome.status, 1)
        XCTAssertTrue(outcome.output.contains("checksums.txt lists no SHA-256 for Halo.zip."), outcome.output)
        XCTAssertNil(rig.installedVersion)
    }

    func test_R13_installRefusesAnAppWhoseSignatureIsBroken() throws {
        let rig = try InstallRig()
        let app = try rig.makeApp(version: "0.2.0")
        try rig.signAdHoc(app)
        try Data("tampered".utf8).write(to: app.appending(path: "Contents/MacOS/Halo"))
        try rig.publish(app)

        let outcome = try rig.run()

        XCTAssertEqual(outcome.status, 1)
        XCTAssertTrue(outcome.output.contains("the code signature of Halo.app is not valid."), outcome.output)
        XCTAssertNil(rig.installedVersion)
    }

    func test_R13_installRefusesAnAppSignedWithoutHalosTeam() throws {
        let rig = try InstallRig()
        let app = try rig.makeApp(version: "0.2.0")
        try rig.signAdHoc(app)
        try rig.publish(app)

        let outcome = try rig.run()

        XCTAssertEqual(outcome.status, 1)
        XCTAssertTrue(outcome.output.contains("Halo.app carries no team signature. Halo's team is LL826YGHVV."), outcome.output)
        XCTAssertNil(rig.installedVersion)
    }

    func test_R13_installRefusesAnAppOfAnotherTeam() throws {
        let rig = try InstallRig()
        try rig.vouch(team: "ABCDE12345")
        try rig.publish(try rig.makeApp(version: "0.2.0"))

        let outcome = try rig.run()

        XCTAssertEqual(outcome.status, 1)
        XCTAssertTrue(outcome.output.contains("Halo.app is signed by team ABCDE12345, not by Halo's team LL826YGHVV."), outcome.output)
        XCTAssertNil(rig.installedVersion)
    }

    func test_R13_installRefusesAnAppGatekeeperRejects() throws {
        let rig = try InstallRig()
        try rig.vouch()
        try rig.fake("spctl", "exit 3")
        try rig.publish(try rig.makeApp(version: "0.2.0"))

        let outcome = try rig.run()

        XCTAssertEqual(outcome.status, 1)
        XCTAssertTrue(outcome.output.contains("Gatekeeper rejects Halo.app: it is not notarized."), outcome.output)
        XCTAssertNil(rig.installedVersion)
    }

    func test_R13_installRefusesAMacOlderThanMacOS15() throws {
        let rig = try InstallRig()
        try rig.vouch()
        try rig.fake("sw_vers", "echo 14.7.2")
        try rig.publish(try rig.makeApp(version: "0.2.0"))

        let outcome = try rig.run()

        XCTAssertEqual(outcome.status, 1)
        XCTAssertTrue(outcome.output.contains("Halo needs macOS 15 or later. This Mac runs macOS 14.7.2."), outcome.output)
        XCTAssertNil(rig.installedVersion)
    }

    func test_R13_installPutsHaloInTheFolderAndOpensIt() throws {
        let rig = try InstallRig()
        try rig.vouch()
        try rig.publish(try rig.makeApp(version: "0.2.0"))

        let outcome = try rig.run()

        XCTAssertEqual(outcome.status, 0, outcome.output)
        XCTAssertEqual(rig.installedVersion, "0.2.0")
        XCTAssertEqual(rig.openedApps, [rig.installedPath])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: rig.applications.path), ["Halo.app"])
    }

    func test_R13_installReplacesAnOlderCopyComparingVersionsAsNumbers() throws {
        let rig = try InstallRig()
        try rig.vouch()
        _ = try rig.makeApp(version: "0.9.0", in: rig.applications)
        try rig.publish(try rig.makeApp(version: "0.10.0"))

        let outcome = try rig.run()

        XCTAssertEqual(outcome.status, 0, outcome.output)
        XCTAssertEqual(rig.installedVersion, "0.10.0")
        XCTAssertTrue(outcome.output.contains("Installed Halo 0.10.0 in "), outcome.output)
    }

    func test_R13_installKeepsANewerCopyAndOpensIt() throws {
        let rig = try InstallRig()
        try rig.vouch()
        _ = try rig.makeApp(version: "0.10.0", in: rig.applications)
        try rig.publish(try rig.makeApp(version: "0.9.0"))

        let outcome = try rig.run()

        XCTAssertEqual(outcome.status, 0, outcome.output)
        XCTAssertEqual(rig.installedVersion, "0.10.0")
        XCTAssertTrue(outcome.output.contains("is newer than 0.9.0. It stays."), outcome.output)
        XCTAssertEqual(rig.openedApps, [rig.installedPath])
    }

    func test_R13_installLeavesARunningOlderCopyInPlace() throws {
        let rig = try InstallRig()
        try rig.vouch()
        try rig.fake("lsappinfo", """
            case "$1" in
              find) echo 'ASN:0x0-0x1-"Halo":' ;;
              info) printf '"LSBundlePath"="%s/Halo.app"\\n' "$(cd "$HALO_INSTALL_DIR" && pwd -P)" ;;
            esac
            """)
        _ = try rig.makeApp(version: "0.1.0", in: rig.applications)
        try rig.publish(try rig.makeApp(version: "0.2.0"))

        let outcome = try rig.run()

        XCTAssertEqual(outcome.status, 1)
        XCTAssertTrue(outcome.output.contains("Quit Halo, then run this command again."), outcome.output)
        XCTAssertEqual(rig.installedVersion, "0.1.0")
        XCTAssertEqual(rig.openedApps, [])
    }
}
