#if HALO_BENCH
import Foundation
import HaloUI
import Metal
import SpriteKit

/// Renders a GraphScene through SKRenderer into a Metal texture, as the window's view would, one frame at a time.
@MainActor final class Offscreen {
    enum Failure: Error { case noGPU }

    /// SKRenderer reads a time of zero as unset, so scene time starts here.
    static let epoch: TimeInterval = 1_000

    private let renderer: SKRenderer
    private let queue: MTLCommandQueue
    private let target: MTLTexture

    init(scene: GraphScene, scale: CGFloat) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw Failure.noGPU }
        let description = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: Int(scene.size.width * scale), height: Int(scene.size.height * scale), mipmapped: false
        )
        description.usage = [.renderTarget]
        description.storageMode = .private
        guard let target = device.makeTexture(descriptor: description) else { throw Failure.noGPU }
        self.queue = queue
        self.target = target
        renderer = SKRenderer(device: device)
        renderer.scene = scene
        renderer.ignoresSiblingOrder = true
        renderer.shouldCullNonVisibleNodes = true
    }

    /// Updates the scene to `time`, renders it and waits for the GPU. Returns the milliseconds it took.
    @discardableResult
    func frame(at time: TimeInterval) -> Double {
        let start = ContinuousClock.now
        renderer.update(atTime: Self.epoch + time)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let commands = queue.makeCommandBuffer() else { return .nan }
        renderer.render(withViewport: CGRect(x: 0, y: 0, width: target.width, height: target.height), commandBuffer: commands, renderPassDescriptor: pass)
        commands.commit()
        commands.waitUntilCompleted()
        return Measure.milliseconds(ContinuousClock.now - start)
    }
}

/// A display loop for an offscreen scene: a frame on each tick while the scene's gate is open, none while it is shut.
/// A shut gate parks the loop until the gate opens, as a paused SKView waits.
@MainActor final class FrameLoop {
    let scene: GraphScene
    let offscreen: Offscreen
    let rate: Double
    /// Runs after each frame, with the moment the GPU finished it.
    var onFrame: (ContinuousClock.Instant) -> Void = { _ in }
    private var wake: CheckedContinuation<Void, Never>?
    private var task: Task<Void, Never>?

    init(scene: GraphScene, offscreen: Offscreen, rate: Double = 120) {
        self.scene = scene
        self.offscreen = offscreen
        self.rate = rate
        scene.gate.onChange = { [weak self] open in if open { self?.resume() } }
    }

    func start() {
        task = Task { await run() }
    }

    func stop() {
        task?.cancel()
        resume()
    }

    private func resume() {
        wake?.resume()
        wake = nil
    }

    private func run() async {
        let start = ContinuousClock.now
        let period = Duration.seconds(1 / rate)
        while !Task.isCancelled {
            if !scene.gate.isOpen { await withCheckedContinuation { wake = $0 } }
            offscreen.frame(at: seconds(since: start))
            onFrame(ContinuousClock.now)
            let next = Int(seconds(since: start) * rate) + 1
            try? await Task.sleep(until: start + period * next, clock: .continuous)
        }
    }

    private func seconds(since start: ContinuousClock.Instant) -> Double {
        Measure.milliseconds(ContinuousClock.now - start) / 1_000
    }
}
#endif
