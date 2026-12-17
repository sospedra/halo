import HaloKit
import SpriteKit

/// Textures follow the zoom in steps, once the camera rests. A sprite in view draws as fine as the zoom asks,
/// within a budget of pixels. A sprite out of view draws no finer than the screen, so a close zoom costs the
/// memory of what it shows and no more.
extension GraphScene {
    /// The pixels the sharp textures in view may take, in bytes.
    static let sharpBudget = 40 << 20

    /// The part of the scene the window shows, and half a window more on each side.
    var viewport: CGRect {
        let pose = rig.pose
        let width = size.width / pose.zoom
        let height = size.height / pose.zoom
        return CGRect(x: pose.center.x - width, y: pose.center.y - height, width: 2 * width, height: 2 * height)
    }

    /// The sharpness the sprites in view draw at: what the zoom asks, or the finest step whose pixels fit the budget.
    func sharpnessInView() -> CGFloat {
        let wanted = TextureStore.sharpness(for: rest.zoom)
        guard wanted > 1 else { return wanted }
        let viewport = viewport
        var points: CGFloat = 0
        for (id, sprite) in sprites where viewport.contains(sprite.position) {
            points += drawings[id].map { footprints.footprint($0, captionScale: captionScale).bounds.area } ?? 0
        }
        let bytes = points * store.scale * store.scale * 4
        let fits = TextureStore.steps.last { $0 <= wanted && bytes * $0 * $0 <= CGFloat(Self.sharpBudget) }
        return max(1, fits ?? 1)
    }

    /// The sharpness a sprite at a point draws at, for the camera as it last came to rest.
    func sharpness(at point: CGPoint) -> CGFloat {
        viewport.contains(point) ? rest.sharpness : min(rest.sharpness, 1)
    }

    /// Queues every sprite whose textures no longer match the zoom, the nearest to the middle of the window first.
    func queueSharpening() {
        rest.sharpness = sharpnessInView()
        sharpenLines()
        let center = rig.pose.center
        let waiting = sprites.filter { $0.value.sharpness != sharpness(at: $0.value.position) }
        blurred = waiting.keys.sorted { a, b in
            Self.distance(waiting[a]?.position, center) > Self.distance(waiting[b]?.position, center)
        }
    }

    /// The marks on the lines in view draw sharp too: a note, an arrow, a badge. They are few, so they draw at once.
    func sharpenLines() {
        for line in lines.values where line.sharpness != sharpness(at: line.position) {
            line.sharpen(to: sharpness(at: line.position), store: store)
        }
    }

    private static func distance(_ point: CGPoint?, _ center: CGPoint) -> CGFloat {
        guard let point else { return .infinity }
        return hypot(point.x - center.x, point.y - center.y)
    }

    /// Draws some of the queued sprites again, for as long as the frame can spare. The rest wait for the next frame.
    /// While nodes still wait to draw their new captions, those come first. While the camera moves, nothing draws.
    func sharpenSome() {
        guard !blurred.isEmpty, debt.isEmpty, !rest.isMoving else { return }
        let deadline = ContinuousClock.now + .seconds(Motion.sharpenBudget)
        repeat {
            guard let id = blurred.popLast() else { break }
            guard let sprite = sprites[id] else { continue }
            if sprite.sharpen(to: sharpness(at: sprite.position), store: store) { work.sharpened += 1 }
        } while ContinuousClock.now < deadline
    }
}

extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
