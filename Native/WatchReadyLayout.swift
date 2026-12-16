#if os(watchOS) || os(macOS)
import SwiftUI
#if os(watchOS)
import WatchKit
#endif

/// The ready screens' layout on the watch, shared by Pull (espresso) and
/// Brew (filter) so the mode button swaps only what has to change: the
/// header, the status, the bean card and the dots sit at the same y in both
/// (design/watchos.md "Ready layout").
///
/// From the top: the toolbar's clearance (the clock and the two buttons),
/// the status slot (a row of issue icons, then one line of text; reserved,
/// so the card never moves when the text fades), the bean card (name,
/// origin, the big grams, the line under them), the dots, and the action
/// line under the hold surface.
enum WatchReadyLayout {
    /// The status may use nearly the full width below the toolbar.
    static let statusSide: CGFloat = 4
    static let dotHeight: CGFloat = 4
    /// The card's rows: name, origin, grams, line.
    static let cardSpacing: CGFloat = 3
    /// The grams' tap area (the bag shows in the same box).
    static let slotWidth: CGFloat = 132
    /// How far the navigation bar that holds the settings gear pushes the content down.
    static let toolbarDrop: CGFloat = 5

    static let metrics = Metrics.current

    /// Sizes by screen height. The ready screen has no scrolling, so the
    /// smaller watches get a smaller card instead of pushing the status
    /// under the clock and the action line off the bottom.
    struct Metrics {
        /// From the content's top to below the toolbar's buttons: the status
        /// never shares a row with the clock.
        let toolbarClearance: CGFloat
        let iconSize: CGFloat
        /// The icon row and the text line under it.
        let statusHeight: CGFloat
        /// The least air between the status and the bean name.
        let statusGap: CGFloat
        let slotHeight: CGFloat
        let gramsSize: CGFloat
        let lineHeight: CGFloat
        let slotTop: CGFloat
        let dotGap: CGFloat
        /// The least air between the dots and the action line.
        let actionGap: CGFloat

        var headerHeight: CGFloat { toolbarClearance + statusHeight }

        /// 45, 46 and 49 mm.
        static let regular = Metrics(toolbarClearance: 30, iconSize: 15, statusHeight: 30, statusGap: 4,
                                     slotHeight: 66, gramsSize: 50, lineHeight: 14, slotTop: 5,
                                     dotGap: 10, actionGap: 4)
        /// 41, 42 and 44 mm.
        static let medium = Metrics(toolbarClearance: 27, iconSize: 14, statusHeight: 28, statusGap: 3,
                                    slotHeight: 54, gramsSize: 44, lineHeight: 13, slotTop: 3,
                                    dotGap: 8, actionGap: 2)
        /// 40 mm.
        static let compact = Metrics(toolbarClearance: 24, iconSize: 13, statusHeight: 26, statusGap: 2,
                                     slotHeight: 44, gramsSize: 38, lineHeight: 12, slotTop: 1,
                                     dotGap: 6, actionGap: 0)

        static func forScreen(height: CGFloat) -> Metrics {
            height >= 240 ? .regular : height >= 215 ? .medium : .compact
        }

        static var current: Metrics {
            #if os(watchOS)
            forScreen(height: WKInterfaceDevice.current().screenBounds.height)
            #else
            .regular
            #endif
        }
    }
}

/// The toolbar's clearance and the status slot under it. Both ready screens
/// put their status here: Pull's issue icons and label, Brew's problem line
/// in the text row.
struct WatchReadyHeader<Status: View>: View {
    @ViewBuilder let status: () -> Status

    var body: some View {
        let metrics = WatchReadyLayout.metrics
        status()
            .frame(maxWidth: .infinity)
            .frame(height: metrics.statusHeight, alignment: .top)
            .padding(.horizontal, WatchReadyLayout.statusSide)
            .padding(.top, metrics.toolbarClearance)
            .frame(height: metrics.headerHeight)
    }
}

/// The bean card and the dots, centred between the header and the action
/// line. The card's rows have fixed heights, so both modes place them alike.
struct WatchReadyCarousel<Card: View, Dots: View>: View {
    @ViewBuilder let card: () -> Card
    @ViewBuilder let dots: () -> Dots

    var body: some View {
        let metrics = WatchReadyLayout.metrics
        VStack(spacing: 0) {
            Spacer(minLength: metrics.statusGap)
            VStack(spacing: metrics.dotGap) {
                card()
                ZStack {
                    Color.clear
                    dots()
                }
                .frame(height: WatchReadyLayout.dotHeight)
            }
            Spacer(minLength: metrics.actionGap)
        }
    }
}

/// The card: the bean's name and origin, the big number (the target in
/// Pull, the dose in Brew; the caller's button, `WatchReadyLayout.slotWidth`
/// wide), and the line under it.
struct WatchReadyCard<Grams: View, Line: View>: View {
    let name: String
    let origin: String?
    @ViewBuilder let grams: () -> Grams
    @ViewBuilder let line: () -> Line

    var body: some View {
        let metrics = WatchReadyLayout.metrics
        VStack(spacing: WatchReadyLayout.cardSpacing) {
            PullReadyBeanTitle(name: name, origin: origin, nameFont: .headline.weight(.medium),
                               descriptionFont: .caption2, muted: Palette.muted)
            grams()
                .padding(.top, metrics.slotTop)
            ZStack {
                Color.clear
                line()
            }
            .font(.caption2.monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(height: metrics.lineHeight)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 4)
    }
}
#endif
