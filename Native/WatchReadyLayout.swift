#if os(watchOS) || os(macOS)
import SwiftUI

enum WatchReadyLayout {
    static let headerHeight: CGFloat = 44
    static let statusInset: CGFloat = 44
    static let dotGap: CGFloat = 10
    static let dotHeight: CGFloat = 4
    static let actionGap: CGFloat = 8
    /// How far the navigation bar that holds the settings gear pushes the content down.
    static let toolbarDrop: CGFloat = 5
}

struct WatchReadyHeader<Settings: View, Status: View>: View {
    @ViewBuilder let settings: () -> Settings
    @ViewBuilder let status: () -> Status

    var body: some View {
        ZStack {
            Color.clear
            status().padding(.horizontal, WatchReadyLayout.statusInset)
            HStack {
                settings()
                Spacer(minLength: 0)
            }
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
