import HaloKit
import SwiftUI

/// The window while the onboarding is open: the app name after the traffic lights, the sky behind,
/// and the sheet in the middle. Clicks on the sky behind the sheet go nowhere.
public struct OnboardingLayer: View {
    let guide: OnboardingGuide
    let drawing: OnboardingSheet.Drawing

    public init(guide: OnboardingGuide, drawing: OnboardingSheet.Drawing = .live) {
        self.guide = guide
        self.drawing = drawing
    }

    public var body: some View {
        if guide.step != nil {
            ZStack {
                Rectangle().fill(Tokens.Onboarding.unselected.color).contentShape(Rectangle()).onTapGesture {}
                    .accessibilityHidden(true)
                VStack {
                    HStack {
                        Text("Halo")
                            .font(TextStyle.ui(TypeScale.title, .semibold).font)
                            .foregroundStyle(Tokens.Text.primary.color)
                        Spacer()
                    }
                    .frame(height: ToolbarMetrics.height)
                    .padding(.top, ToolbarMetrics.margin)
                    .padding(.leading, ToolbarMetrics.titleInset)
                    Spacer()
                }
                OnboardingSheet(guide: guide, drawing: drawing)
            }
        }
    }
}

/// The status line of the work behind the sheet, after the person opened Halo before Core was live.
/// It sits in the bottom row of the toolbar until Core is live.
public struct ScanCapsule: View {
    let guide: OnboardingGuide

    public init(guide: OnboardingGuide) { self.guide = guide }

    public var body: some View {
        let line = guide.work
        if guide.step == nil, guide.leftEarly, !line.done {
            VStack {
                Spacer()
                WorkStatus(line: line)
                    .padding(.horizontal, ToolbarMetrics.paddingX)
                    .frame(height: ToolbarMetrics.height)
                    .haloGlass(Capsule())
                    .padding(.bottom, ToolbarMetrics.margin)
            }
        }
    }
}
