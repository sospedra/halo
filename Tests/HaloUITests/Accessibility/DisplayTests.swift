import AppKit
import HaloKit
import HaloUI
import SwiftUI
import XCTest

/// A5, A6, A7 and A9: Reduce Motion, Increase Contrast, Text size and Reduce Transparency,
/// each followed at once, with no restart.
@MainActor final class DisplayTests: XCTestCase {
    private func settled(_ world: World, _ options: GraphOptions) throws -> (GraphScene, Headless) {
        let scene = Scenes.scene(world, options: options)
        scene.layout.settle()
        let headless = try XCTUnwrap(Headless(scene: scene))
        headless.frame(at: 0)
        scene.fit(animated: false)
        headless.frame(at: AuditScreens.settled)
        return (scene, headless)
    }

    // MARK: - A5

    /// The inspector slides in from the trailing edge, and fades in place under Reduce Motion.
    func test_A5_inspectorFadesUnderReduceMotion() {
        XCTAssertEqual(PanelEntrance.current(reduceMotion: true), .fade)
        XCTAssertEqual(PanelEntrance.current(reduceMotion: false), .slide)
        XCTAssertEqual(PanelEntrance.fade.animation, Motion.inspectorReduced)
    }

    /// With Reduce Motion, 5 s of the busy fixture draw the same picture: no orbit, breath, swell or turning dot.
    /// Without it, the same 5 s move, so the check can see motion.
    func test_A5_reduceMotionLeavesNoMovingSprite() throws {
        var options = GraphOptions.board
        options.reduceMotion = true
        let world = try Scenes.world("busy")
        let (scene, headless) = try settled(world, options)
        XCTAssertFalse(world.nodes.keys.contains { scene.drawing(of: $0)?.animates == true })
        let start = try XCTUnwrap(headless.image())
        for second in 1...5 { headless.frame(at: AuditScreens.settled + Double(second)) }
        XCTAssertEqual(Pixels(start)?.bytes, Pixels(try XCTUnwrap(headless.image()))?.bytes, "a sprite moved")

        let (moving, live) = try settled(world, GraphOptions.board)
        let before = try XCTUnwrap(live.image())
        moving.layout.advance(ticks: 120)
        live.frame(at: AuditScreens.settled + 1.3)
        XCTAssertNotEqual(Pixels(before)?.bytes, Pixels(try XCTUnwrap(live.image()))?.bytes)
    }

    /// A message with Reduce Motion brightens its whole line in place. Nothing travels along it.
    func test_A5_aMessageBrightensItsLineInsteadOfTravelling() throws {
        var options = GraphOptions.board
        options.reduceMotion = true
        XCTAssertNil(try swellHalfway(options), "no bulge runs along the line")
        XCTAssertNotNil(try swellHalfway(GraphOptions.board), "without Reduce Motion the bulge travels")
    }

    /// The swell of a talks line 300 ms after its message leaves. The line rests first, whatever state the fixture
    /// gives it, so the message under test is the one that starts the swell.
    private func swellHalfway(_ options: GraphOptions) throws -> (position: Double, gain: Double)? {
        let world = try Scenes.world("busy")
        let (scene, headless) = try settled(world, options)
        var edge = try XCTUnwrap(world.edges.values.sorted { $0.id.raw < $1.id.raw }.first { $0.kind == .talks })
        edge.state = "steady"
        scene.apply(Self.patch(edge, at: world.at.addingTimeInterval(1)))
        headless.frame(at: AuditScreens.settled + 0.05)
        XCTAssertNil(scene.swell(of: edge.id), "the line rests before the message leaves")
        edge.state = "travelling"
        scene.apply(Self.patch(edge, at: world.at.addingTimeInterval(2)))
        headless.frame(at: AuditScreens.settled + 0.1)
        headless.frame(at: AuditScreens.settled + 0.4)
        return scene.swell(of: edge.id)
    }

    private static func patch(_ edge: HaloKit.Edge, at moment: Date) -> WorldPatch {
        var patch = WorldPatch(at: moment)
        patch.edges = [edge]
        return patch
    }

    /// The four macOS settings reach the graph the moment they change, with no restart.
    func test_A5_displaySettingsFollowTheMacWithoutARestart() throws {
        let scene = Scenes.scene(try Scenes.world("busy"))
        var display = SystemDisplay()
        scene.accessibility.followSystem(scene) { display }
        XCTAssertFalse(scene.options.reduceMotion)
        display.reduceMotion = true
        display.increaseContrast = true
        display.reduceTransparency = true
        display.differentiateWithoutColor = true
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        XCTAssertEqual(scene.options.following(display), scene.options)
        XCTAssertTrue(scene.options.reduceMotion && scene.options.increaseContrast && scene.options.reduceTransparency)
        XCTAssertTrue(scene.options.showsSymbols)
    }

    // MARK: - A6

    /// Every caption, name and label of the busy fixture keeps 4.5:1 against the brightest sky pixel behind it.
    func test_A6_captionsKeepContrastAgainstTheBrightestSky() throws {
        let stage = try AuditScreens.stage("busy")
        XCTAssertGreaterThan(stage.texts.count, 30)
        for text in stage.texts {
            let others = stage.texts.map(\.frame).filter { $0 != text.frame }
            let sky = try XCTUnwrap(SkySample.brightest(in: stage.sky, around: text.frame, skipping: others), text.text)
            for tone in text.tones {
                XCTAssertGreaterThanOrEqual(Contrast.ratio(tone, on: sky), 4.5, "\(text.text) on #\(String(sky.hex, radix: 16))")
            }
        }
    }

    /// Increase Contrast: white text, lines 1.5 times their width, opaque glass and a flat sky in sky.base.
    func test_A6_increaseContrastWhitensTextThickensLinesAndFlattensTheSky() throws {
        let world = try Scenes.world("busy")
        var options = GraphOptions.board
        options.increaseContrast = true
        let plain = Scenes.scene(world)
        let (scene, headless) = try settled(world, options)
        for text in scene.texts() {
            XCTAssertTrue(text.tones.allSatisfy { $0.hex == 0xFFFFFF }, text.text)
        }
        for edge in world.edges.values {
            guard let wide = scene.line(of: edge.id), let thin = plain.line(of: edge.id) else { continue }
            XCTAssertEqual(wide.width, thin.width * 1.5, accuracy: 1e-9)
        }
        XCTAssertEqual(GlassDrawing.current(reduceTransparency: false, increaseContrast: true), .opaque)
        scene.showsSkyOnly(true)
        headless.frame(at: AuditScreens.settled + 0.1)
        XCTAssertTrue(Self.isEmpty(try XCTUnwrap(headless.image())), "no color field draws")
        let sky = try XCTUnwrap(Self.render(SkyView().environment(\._colorSchemeContrast, .increased)))
        XCTAssertTrue(Self.isFlat(sky, Tokens.Sky.base))
    }

    /// Increase Contrast draws every text of the window's panels in white, as it does the graph's captions.
    func test_A6_increaseContrastDrawsPanelTextWhite() throws {
        let stage = try AuditScreens.stage("needs-you")
        let panels = ZStack {
            Toolbar(model: stage.model) { _ in }
            EmptyStates(facts: stage.model.facts, openSetup: {})
        }
        let plain = Self.textTones(ScreenAudit("plain", backdrop: stage.backdrop, content: panels))
        let contrast = Self.textTones(ScreenAudit("contrast", backdrop: stage.backdrop, content: panels.environment(\._colorSchemeContrast, .increased)))
        XCTAssertTrue(plain.contains { $0.hex != 0xFFFFFF }, "without the setting, panel text keeps its tones")
        XCTAssertFalse(contrast.isEmpty)
        XCTAssertTrue(contrast.allSatisfy { $0.hex == 0xFFFFFF }, "\(contrast.map { String($0.hex, radix: 16) })")
    }

    private static func textTones(_ audit: ScreenAudit) -> [Tone] {
        audit.elements.filter { $0.role == "AXStaticText" }.flatMap(\.textRuns).compactMap(\.color).compactMap(ScreenAudit.tone)
    }

    // MARK: - A7

    /// No text of the graph is under 11 pt. The Text size setting scales captions, names, labels and panels.
    func test_A7_noTextIsUnder11PointsAndTextSizeScalesCaptions() throws {
        let stage = try AuditScreens.stage("busy")
        XCTAssertTrue(stage.texts.allSatisfy { $0.size >= TypeScale.minimum - 0.01 }, "\(stage.texts.filter { $0.size < 11 })")
        var world = try Scenes.world("busy")
        world.settings = [AppearanceSettings.textSize: .number(1.3)]
        let (scene, _) = try settled(world, GraphOptions.board)
        XCTAssertEqual(scene.options.textSize, 1.3)
        let large = Dictionary(scene.texts().map { ($0.text, $0.size) }) { first, _ in first }
        let small = Dictionary(stage.texts.map { ($0.text, $0.size) }) { first, _ in first }
        for text in ["Thinking · 4m", "3/7 · +128 −40 · $1.84", "web-perf", "LANTERN"] {
            XCTAssertEqual(try XCTUnwrap(large[text], text), try XCTUnwrap(small[text], text) * 1.3, accuracy: 0.05, text)
        }
        let text = Text("Context").haloFont(.ui(TypeScale.body, .regular)).environment(\.haloTextSize, 1.3)
        let panel = ScreenAudit("panel", backdrop: Backdrop(size: CGSize(width: 300, height: 100), sky: stage.sky), content: text)
        let sizes = panel.elements.flatMap(\.textRuns).compactMap(\.size)
        XCTAssertEqual(sizes, [TypeScale.body * 1.3])
    }

    /// The window sets the Text size at its root, and every text of the toolbar scales by it.
    func test_A7_textSizeScalesThePanels() throws {
        let stage = try AuditScreens.stage("busy")
        var settings = stage.world.settings
        settings[AppearanceSettings.textSize] = .number(1.3)
        let scale = AppearanceSettings.textScale(settings)
        XCTAssertEqual(scale, 1.3)
        let toolbar = Toolbar(model: stage.model) { _ in }
        let plain = Self.textSizes(ScreenAudit("plain", backdrop: stage.backdrop, content: toolbar))
        let large = Self.textSizes(ScreenAudit("large", backdrop: stage.backdrop, content: toolbar.environment(\.haloTextSize, scale)))
        XCTAssertFalse(plain.isEmpty)
        XCTAssertEqual(large.count, plain.count)
        for (big, small) in zip(large, plain) { XCTAssertEqual(big, small * 1.3, accuracy: 0.05) }
    }

    /// The size of each text of one run. A combined element, such as the usage capsule, reports no true size per run.
    private static func textSizes(_ audit: ScreenAudit) -> [CGFloat] {
        audit.elements.filter { $0.role == "AXStaticText" }.map(\.textRuns).filter { $0.count == 1 }.compactMap(\.first?.size)
    }

    // MARK: - A9

    /// Reduce Transparency: opaque panels, a flat sky with no color field, and no grain.
    func test_A9_reduceTransparencyDrawsOpaquePanelsAFlatSkyAndNoGrain() throws {
        let window = ZStack {
            SkyView()
            GrainView()
            Color.clear.frame(width: 200, height: 120).haloGlass(RoundedRectangle(cornerRadius: Metrics.panelRadius))
        }
        .environment(\._accessibilityReduceTransparency, true)
        let image = try XCTUnwrap(Self.render(window, size: CGSize(width: 400, height: 300)))
        try Checkout.writePNG(image, to: Checkout.build.appending(path: "a9-reduce-transparency.png"))
        let pixels = try XCTUnwrap(Pixels(image))
        XCTAssertEqual(pixels.tone(at: CGPoint(x: 10, y: 10))?.hex, Tokens.Sky.base.hex, "a flat sky with no grain")
        XCTAssertEqual(pixels.tone(at: CGPoint(x: 200, y: 150))?.hex, Tokens.Glass.opaque.hex, "an opaque panel")
        XCTAssertTrue(Self.isFlat(try XCTUnwrap(Self.render(ZStack { SkyView(); GrainView() }.environment(\._accessibilityReduceTransparency, true))), Tokens.Sky.base))

        var options = GraphOptions.board
        options.reduceTransparency = true
        let (scene, headless) = try settled(try Scenes.world("busy"), options)
        scene.showsSkyOnly(true)
        headless.frame(at: AuditScreens.settled + 0.1)
        XCTAssertTrue(Self.isEmpty(try XCTUnwrap(headless.image())), "no color field draws")
    }

    // MARK: - Pictures

    static func render(_ view: some View, size: CGSize = CGSize(width: 320, height: 200)) -> CGImage? {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = 1
        return renderer.cgImage
    }

    /// Every pixel holds the same tone.
    static func isFlat(_ image: CGImage, _ tone: Tone) -> Bool {
        guard let pixels = Pixels(image) else { return false }
        return Pixels.points(in: CGRect(x: 0, y: 0, width: image.width, height: image.height)).allSatisfy { pixels.tone(at: $0)?.hex == tone.hex }
    }

    /// The scene drew nothing: every pixel is clear.
    static func isEmpty(_ image: CGImage) -> Bool {
        guard let pixels = Pixels(image) else { return false }
        return stride(from: 3, to: pixels.bytes.count, by: 4).allSatisfy { pixels.bytes[$0] == 0 }
    }
}
