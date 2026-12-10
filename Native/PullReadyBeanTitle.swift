import SwiftUI

struct PullReadyBeanTitle: View {
    let name: String
    let origin: String?
    let nameFont: Font
    let descriptionFont: Font
    let muted: Color

    var body: some View {
        let description = origin.flatMap { value in
            value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value
        }
        VStack(spacing: 2) {
            Text(name)
                .font(nameFont)
                .lineLimit(1, reservesSpace: true)
                .minimumScaleFactor(0.7)
            Text(description ?? " ")
                .font(descriptionFont)
                .foregroundStyle(muted)
                .lineLimit(1, reservesSpace: true)
                .minimumScaleFactor(0.8)
                .accessibilityHidden(description == nil)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}
