import Foundation

/// One measured value of a budget, as a probe prints it: `{"name", "value", "detail"}`.
struct Measurement: Decodable {
    let name: String
    let value: Double
    let detail: String
}

/// This checkout, found from this file: Tests/Bench/Checkout.swift. Bench builds and runs everything inside it.
struct Checkout {
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    var build: URL { root.appending(path: ".build") }
    var fixtures: URL { root.appending(path: "Fixtures") }
    var work: URL { build.appending(path: "bench-work") }

    func log(_ name: String) -> URL { build.appending(path: "bench-\(name).log") }

    /// HaloApp with the probes, in its own scratch folder, so the flag never reaches the main build.
    /// It optimizes for size, as `scripts/bundle-app --release` does, so the probes time the code that ships.
    func buildProbes() async throws -> URL {
        let arguments = [
            "swift", "build", "-c", "release", "--product", "HaloApp", "--scratch-path", ".build/bench",
            "-Xswiftc", "-DHALO_BENCH", "-Xswiftc", "-Osize",
        ]
        try await Run.logged(Run.env, arguments, log: log("build"), in: root, timeout: .seconds(1_800))
        let path = try await Run.capture(Run.env, arguments + ["--show-bin-path"], log: log("build"), in: root, timeout: .seconds(120))
        return URL(filePath: String(decoding: path, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)).appending(path: "HaloApp")
    }

    /// The release bundle a person installs, as `scripts/bundle-app --release` assembles it.
    func bundleApp() async throws -> URL {
        try await Run.logged(root.appending(path: "scripts/bundle-app"), ["--release"], log: log("bundle"), in: root, timeout: .seconds(1_800))
        return build.appending(path: "Halo.app")
    }

    /// The bundle's size on disk, as `du -sk` counts it, in MB.
    func bundleSize(_ app: URL) throws -> [String: Measurement] {
        let output = try Run.now(URL(filePath: "/usr/bin/du"), ["-sk", app.path])
        let kilobytes = Double(output.split(separator: "\t").first ?? "") ?? .nan
        return ["bundle-size": Measurement(name: "bundle-size", value: kilobytes / 1_024, detail: "scripts/bundle-app --release, du -sk")]
    }

    /// The probes' databases and homes are large, so they never stay in the build folder.
    func clean() {
        try? FileManager.default.removeItem(at: work)
    }
}
