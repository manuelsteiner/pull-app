#if os(watchOS) || os(macOS)
import SwiftUI

enum WatchReadyLayout {
    static let headerHeight: CGFloat = 44
    static let statusInset: CGFloat = 44
    /// Below the toolbar the status may use nearly the full width.
    static let statusSide: CGFloat = 14
    /// How far below the header's bottom edge the status hangs.
    static let statusDrop: CGFloat = 6
    static let dotGap: CGFloat = 10
    static let dotHeight: CGFloat = 4
    static let actionGap: CGFloat = 8
    /// How far the navigation bar that holds the settings gear pushes the content down.
    static let toolbarDrop: CGFloat = 5
}

struct WatchReadyHeader<Settings: View, Status: View>: View {
    @ViewBuilder let settings: () -> Settings
    @ViewBuilder let status: () -> Status

    /// The status sits at the header's bottom edge, below the toolbar's
    /// buttons: centred in the header it sat under the clock, which covered
    /// it on the watch.
    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear
            HStack {
                settings()
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
            status()
                .padding(.horizontal, WatchReadyLayout.statusSide)
                .offset(y: WatchReadyLayout.statusDrop)
        }
        .frame(height: WatchReadyLayout.headerHeight)
    }
}

struct WatchReadyCarousel<Card: View, Dots: View>: View {
    @ViewBuilder let card: () -> Card
    @ViewBuilder let dots: () -> Dots

    var body: some View {
        VStack(spacing: WatchReadyLayout.dotGap) {
            card()
            ZStack {
                Color.clear
                dots()
            }
            .frame(height: WatchReadyLayout.dotHeight)
        }
    }
}
#endif
