import AppKit
import CoreServices
import HaloKit
import HaloUI
import ServiceManagement
import SwiftUI

/// The onboarding of § Screens › Onboarding in the window: it opens at the first launch and at the stored step,
/// and from Help › Welcome to Halo. A replay opens it only with `--onboarding <step>`, so a replay shows the graph.
extension Shell {
    func makeOnboarding() -> OnboardingGuide {
        var system = OnboardingSystem(
            ask: { [weak self] ask in await self?.grant(ask) ?? .unavailable },
            steps: { [weak self] in await self?.core.setup.steps() ?? [:] },
            showReadOnly: { [weak self] sessions in self?.frame(sessions) }
        )
        system.commandLink = settings.commandLink
        let window = OnboardingWindow(
            handle: { [weak self] event in self?.handle(event) },
            send: { [weak self] intent in self?.send(intent) }
        )
        return OnboardingGuide(model: model, window: window, system: system)
    }

    /// At launch, once the World loaded.
    func openOnboarding() {
        if let step = options.onboarding { return onboarding.open(at: step) }
        guard options.replay == nil else { return }
        onboarding.openAtLaunch()
    }

    /// Help › Welcome to Halo.
    func openWelcome() {
        openWindow()
        NSApp.activate()
        onboarding.openFromHelp()
    }

    /// An Allow button of step 3. A replay touches no permission of this Mac.
    private func grant(_ ask: OnboardingAsk) async -> OnboardingGrant {
        guard options.replay == nil else { return .unavailable }
        switch ask {
        case .notifications:
            guard let system = core.system else { return .unavailable }
            return await system.authorize() ? .allowed : .denied
        case .terminals:
            return await TerminalAutomation.ask()
        }
    }

    /// Show them, on step 7: the camera frames the read-only sessions and stays there.
    private func frame(_ sessions: [NodeID]) {
        let boxes = sessions.compactMap { id -> CGRect? in
            guard let point = scene.position(of: id) else { return nil }
            let radius = CGFloat(scene.drawing(of: id)?.radius ?? 0) + Metrics.hitArea
            return CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius)
        }
        guard let first = boxes.first else { return }
        handle(.camera)
        let bounds = boxes.dropFirst().reduce(first) { $0.union($1) }
        scene.move(to: CameraPlan.fit(bounds, in: scene.size, inset: inspectorInset))
    }
}

/// Help › Welcome to Halo.
struct WelcomeCommands: Commands {
    let delegate: AppDelegate

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("Welcome to Halo") { delegate.shell?.openWelcome() }
        }
    }
}

/// The Automation prompt for Terminal and iTerm2. macOS asks only for a terminal that runs.
enum TerminalAutomation {
    static let terminals = ["com.apple.Terminal", "com.googlecode.iterm2"]

    static func ask() async -> OnboardingGrant {
        await Task.detached { grant(terminals.map(status)) }.value
    }

    static func grant(_ answers: [OSStatus]) -> OnboardingGrant {
        if answers.contains(noErr) { return .allowed }
        if answers.contains(OSStatus(errAEEventNotPermitted)) { return .denied }
        return .unavailable
    }

    /// Asks macOS, which shows its prompt the first time. procNotFound when the terminal does not run.
    private static func status(_ bundle: String) -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundle)
        guard let address = target.aeDesc else { return OSStatus(procNotFound) }
        return AEDeterminePermissionToAutomateTarget(address, typeWildCard, typeWildCard, true)
    }
}

/// Open at login (§ Storage and restart › Surviving a restart): a launchd agent from the plist inside the bundle,
/// with RunAtLoad and KeepAlive, so launchd starts Halo at login and starts it again after a crash.
/// `scripts/bundle-app` writes the plist. Only an installed copy registers it: never dev, replay or test runs.
enum LaunchAgent {
    static let flag = "--launch-agent"

    static var plistName: String { "\(Bundle.main.bundleIdentifier ?? "me.sospedra.halo").agent.plist" }

    static func set(_ on: Bool) {
        let agent = SMAppService.agent(plistName: plistName)
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            if on, agent.status != .enabled { try agent.register() }
            if !on, agent.status == .enabled { try agent.unregister() }
        } catch {
            Console.error("Halo could not change its launch agent: \(error)")
        }
    }

    /// launchd starts the agent as soon as it is registered, while the copy that registered it still runs.
    /// That second copy steps aside with a clean exit, which KeepAlive does not restart.
    static func yields(_ options: LaunchOptions) -> Bool {
        guard options.launchAgent, let bundle = Bundle.main.bundleIdentifier else { return false }
        let me = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundle).contains {
            $0.processIdentifier != me && $0.bundleURL == Bundle.main.bundleURL
        }
    }
}
