import SwiftUI

extension Motion {
    public enum Launch {
        /// The mark holds over the sky for about a second, then fades into the graph.
        public static let hold = 1.0
        public static let fade = Timing(0.45, .easeInOut)
    }
}

extension Metrics {
    public enum Launch {
        /// The launch mark draws this many times the size of the mark of the Welcome step.
        public static let magnification: CGFloat = 1.5
    }
}

/// The Halo mark at launch: it shows centred over the sky from the first frame, holds, then fades into the graph.
/// With Reduce Motion it shows and hides with no fade. The graph draws under the sky the whole time, so the mark
/// never holds its first frame back.
public struct LaunchMark: Sendable, Equatable {
    public var reduceMotion: Bool

    public init(reduceMotion: Bool) {
        self.reduceMotion = reduceMotion
    }

    /// The seconds from the launch until only the graph shows.
    public var length: TimeInterval {
        Motion.Launch.hold + (reduceMotion ? 0 : Motion.Launch.fade.seconds)
    }

    /// How much of the mark and its sky shows `seconds` after the launch, from 1 to 0.
    public func opacity(after seconds: TimeInterval) -> Double {
        let fade = Motion.Launch.fade
        guard seconds >= Motion.Launch.hold else { return 1 }
        guard !reduceMotion else { return 0 }
        return 1 - fade.curve.value((seconds - Motion.Launch.hold) / fade.seconds)
    }

    public func isOver(after seconds: TimeInterval) -> Bool {
        seconds >= length
    }
}

/// One frame of the launch: the sky with the mark in its middle, over the whole window. It takes the clicks
/// only while it hides the window, and VoiceOver reads the window under it.
public struct LaunchMarkFrame: View {
    let launch: LaunchMark
    let elapsed: TimeInterval
    let picture: HaloMark.Picture?
    let sky: SkyLook

    public init(launch: LaunchMark, elapsed: TimeInterval, picture: HaloMark.Picture?, sky: SkyLook = SkyLook()) {
        self.launch = launch
        self.elapsed = elapsed
        self.picture = picture
        self.sky = sky
    }

    public var body: some View {
        let opacity = launch.opacity(after: elapsed)
        ZStack {
            SkyView(look: sky)
            GrainView(look: sky)
            if let picture { Image(decorative: picture.image, scale: picture.scale) }
        }
        .opacity(opacity)
        .allowsHitTesting(opacity == LaunchMark.solid)
        .accessibilityHidden(true)
    }
}

extension LaunchMark {
    static let solid = 1.0
}

/// The launch over the window, from `since`, the moment of the launch. The mark is drawn after the first frame
/// of the window, so it never holds that frame back. Once the launch is over, the layer draws nothing.
public struct LaunchMarkLayer: View {
    let since: Date
    let sky: SkyLook
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @State private var picture: HaloMark.Picture?
    @State private var over = false

    public init(since: Date, sky: SkyLook = SkyLook()) {
        self.since = since
        self.sky = sky
    }

    public var body: some View {
        let launch = LaunchMark(reduceMotion: reduceMotion)
        if !over {
            TimelineView(.animation) { moment in
                LaunchMarkFrame(
                    launch: launch, elapsed: moment.date.timeIntervalSince(since), picture: picture ?? HaloMark.drawn, sky: sky
                )
            }
            .task {
                picture = HaloMark.launch(scale: displayScale)
                try? await Task.sleep(for: .seconds(launch.length - Date().timeIntervalSince(since)))
                over = true
                HaloMark.forget()
            }
        }
    }
}
