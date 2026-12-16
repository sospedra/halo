import HaloKit
import HaloUI
import SwiftUI
import XCTest

/// Renders each onboarding step over its sky offscreen, at the boards' 1440 by 900, into
/// .build/onboarding-1.png to .build/onboarding-7.png, to read beside the Onboarding boards.
/// The sky fills in from step to step, as Core boots behind the sheet.
@MainActor final class OnboardingRenderTests: XCTestCase {
    typealias Worlds = OnboardingWorlds

    func test_onboardingRendersEachStep() async throws {
        for step in OnboardingFlow.steps {
            let (sky, rig) = try await stage(step)
            let image = try XCTUnwrap(render(sky: sky, guide: rig.guide))
            XCTAssertEqual(image.width, Int(Scenes.board.width))
            XCTAssertEqual(rig.guide.step, step)
            try Checkout.writePNG(image, to: Checkout.build.appending(path: "onboarding-\(step).png"))
        }
    }

    /// The sky behind a step, and a guide open at that step over the World the sheet reads.
    private func stage(_ step: Int) async throws -> (World, GuideRig) {
        let busy = try Scenes.world("busy")
        let sky = try Self.sky(step, busy)
        let rig = GuideRig(Self.sheetWorld(step, sky))
        rig.listed = step == OnboardingFlow.connect ? Worlds.listed : [:]
        if step == OnboardingFlow.last { Self.noteReadOnly(rig, busy) }
        rig.guide.open(at: step)
        await rig.guide.refreshSteps()
        return (sky, rig)
    }

    /// Step 1 over an empty sky. Steps 2 and 3 show the sessions as outlines, then a few come alive.
    static func sky(_ step: Int, _ busy: World) throws -> World {
        switch step {
        case 1: try Scenes.world("empty")
        case 2: Worlds.outlines(busy)
        case 3: Worlds.outlines(busy, live: ["auth-statechart"])
        case 4: Worlds.outlines(busy, live: ["auth-statechart", "migrations", "spritekit"])
        default: busy
        }
    }

    /// The World the sheet reads: chart 13 before the choice on step 2, the hooks in after it, Core live on step 7.
    static func sheetWorld(_ step: Int, _ sky: World) -> World {
        var world = sky
        world.providers = step == 1 ? [:] : [ProviderID("claude-code"): step == 2 ? "hookless" : "hooked"]
        world.setup = step == 2 ? Worlds.fresh(sky).setup : [Worlds.hooks: "applied", Worlds.statusLine: "applied"]
        if step == OnboardingFlow.last { world.core = "live" }
        return world
    }

    /// Two sessions were live when the hooks went in: they stay read-only until they restart.
    static func noteReadOnly(_ rig: GuideRig, _ busy: World) {
        let world = rig.model.world
        rig.model.show(Worlds.outlines(busy, live: ["auth-statechart", "migrations"]))
        var patch = WorldPatch(at: busy.at)
        patch.setup = [Worlds.hooks: "applied"]
        rig.guide.observe(patch)
        rig.model.show(world)
    }

    private func render(sky world: World, guide: OnboardingGuide) throws -> CGImage? {
        let scene = Scenes.scene(world)
        scene.layout.settle()
        let headless = try XCTUnwrap(Headless(scene: scene))
        headless.frame(at: 0)
        scene.fit(animated: false)
        headless.frame(at: Motion.swell.seconds / 2)
        let sky = try XCTUnwrap(headless.snapshot())
        let window = ZStack {
            Image(decorative: sky, scale: 1)
            OnboardingLayer(guide: guide, drawing: .picture)
        }
        .frame(width: Scenes.board.width, height: Scenes.board.height)
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: window)
        renderer.scale = 1
        return renderer.cgImage
    }
}
