import CryptoKit
import Foundation
import XCTest

/// install.sh from this repository, run as the curl line runs it, against a release folder reached through file URLs.
/// Everything lives in one temporary folder: the release, the install folder and fake system tools that come first in PATH.
final class InstallRig {
    struct Outcome {
        let status: Int32
        let output: String
    }

    static let team = "LL826YGHVV"

    let root: URL
    let release: URL
    let applications: URL
    private let tools: URL
    private let openLog: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "r13-\(UUID().uuidString.prefix(8))")
        release = root.appending(path: "release")
        applications = root.appending(path: "Applications")
        tools = root.appending(path: "bin")
        openLog = root.appending(path: "opened.txt")
        for folder in [release, applications, tools, root.appending(path: "build")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try fake("open", "echo \"$1\" >> '\(openLog.path)'")
        try fake("lsappinfo", "exit 0")
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    var installed: URL { applications.appending(path: "Halo.app") }

    var installedVersion: String? { Self.version(of: installed) }

    /// The apps install.sh opened, as real paths: the temporary folder sits behind the /var link.
    var openedApps: [String] {
        let text = (try? String(contentsOf: openLog, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map { URL(filePath: String($0)).resolvingSymlinksInPath().path }
    }

    var installedPath: String { installed.resolvingSymlinksInPath().path }

    /// A small Halo.app: its Info.plist and a copy of /usr/bin/true as the executable. Unsigned until signed.
    func makeApp(version: String, in folder: URL? = nil) throws -> URL {
        let app = (folder ?? root.appending(path: "build/\(version)")).appending(path: "Halo.app")
        let macOS = app.appending(path: "Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: macOS.appending(path: "Halo"))
        let info: [String: String] = [
            "CFBundleExecutable": "Halo",
            "CFBundleIdentifier": "me.sospedra.halo",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": version,
        ]
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: app.appending(path: "Contents/Info.plist"))
        return app
    }

    /// A valid signature with no team, as anyone can make.
    func signAdHoc(_ app: URL) throws {
        try Self.tool("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
    }

    /// Zips the app into the release as Halo.zip. checksums.txt lists its SHA-256, or the given lines.
    func publish(_ app: URL, checksums: String? = nil) throws {
        let zip = release.appending(path: "Halo.zip")
        try Self.tool("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path])
        let digest = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
        let lines = checksums ?? "\(digest)  Halo.zip\n"
        try lines.write(to: release.appending(path: "checksums.txt"), atomically: true, encoding: .utf8)
    }

    /// Fake codesign and spctl that report a Developer ID signature of this team and a notarization, as a release has.
    func vouch(team: String = InstallRig.team) throws {
        try fake("codesign", """
            if [ "$1" = "-dv" ]; then printf 'Identifier=me.sospedra.halo\\nTeamIdentifier=\(team)\\n' >&2; fi
            exit 0
            """)
        try fake("spctl", "exit 0")
    }

    /// A tool of the same name that runs this shell script instead of the system one.
    func fake(_ name: String, _ script: String) throws {
        let url = tools.appending(path: name)
        try "#!/bin/sh\n\(script)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    func run() throws -> Outcome {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = [Fixture.root.appending(path: "install.sh").path]
        process.environment = [
            "PATH": "\(tools.path):/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": root.path,
            "TMPDIR": root.path,
            "HALO_BASE_URL": "file://\(release.path)",
            "HALO_INSTALL_DIR": applications.path,
        ]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Outcome(status: process.terminationStatus, output: String(decoding: output, as: UTF8.self))
    }

    static func version(of app: URL) -> String? {
        guard let data = try? Data(contentsOf: app.appending(path: "Contents/Info.plist")) else { return nil }
        let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        return info?["CFBundleShortVersionString"] as? String
    }

    private static func tool(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "\(path) \(arguments.joined(separator: " "))")
    }
}
