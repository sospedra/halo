import Foundation
import HaloFixtures

/// The flags of one app run. An unknown argument, such as one macOS adds, is skipped.
///
/// 1. `--dev`: port 4257 and the data folder Halo-dev, so it runs beside an installed Halo.
/// 2. `--replay <file>`: FixtureProvider alone replays the log at 10x on a temporary database.
/// 3. `--replay-speed <x>`: replays at x times the recorded pace. `--replay-instant` applies the whole log at once.
/// 4. `--snapshot <png>`: writes the window content to the file once the World has loaded.
/// 5. `--quit-after <seconds>`: quits that long after launch. A snapshot then waits for the quit.
/// 6. `--onboarding <step>`: opens the onboarding at that step, also in a replay.
/// 7. `--launch-agent`: launchd started this run from the agent plist.
/// 8. `--history`: opens the window on History.
/// 9. `--icon <folder>`: writes the files of the app icon into the folder and exits. Nothing else starts.
struct LaunchOptions: Equatable {
    static let replaySpeed = 10.0

    var dev = false
    var replay: URL?
    var speed = ReplaySpeed.times(LaunchOptions.replaySpeed)
    var snapshot: URL?
    var quitAfter: Duration?
    var onboarding: Int?
    var launchAgent = false
    var history = false
    var icon: URL?

    init(arguments: [String]) {
        var rest = arguments.dropFirst()
        while let flag = rest.popFirst() {
            switch flag {
            case "--dev": dev = true
            case "--replay": replay = rest.popFirst().map(Self.file)
            case "--replay-speed": speed = rest.popFirst().flatMap(Double.init).map(ReplaySpeed.times) ?? speed
            case "--replay-instant": speed = .instant
            case "--snapshot": snapshot = rest.popFirst().map(Self.file)
            case "--quit-after": quitAfter = rest.popFirst().flatMap(Double.init).map { .seconds($0) }
            case "--onboarding": onboarding = rest.popFirst().flatMap { Int($0) }
            case LaunchAgent.flag: launchAgent = true
            case "--history": history = true
            case "--icon": icon = rest.popFirst().map(Self.file)
            default: continue
            }
        }
    }

    /// A relative path counts from the folder the app was started in.
    private static func file(_ path: String) -> URL {
        URL(filePath: (path as NSString).expandingTildeInPath, relativeTo: .currentDirectory()).absoluteURL.standardizedFileURL
    }
}
