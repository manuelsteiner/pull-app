#if os(iOS)
import Charts
import SwiftUI

/// The bean page's Dial-in card (Pull Web's `dial_in`): grind against time
/// for one setup at a time, espresso and filter each in their own block.
/// The server names, orders and preselects the setups; a chip switches
/// between them when there's more than one.
struct WebDialInCard: View {
    let library: PullWebLibrary
    let dialIn: WebDialIn
    /// The setup picked in each block, by label, so a pick survives a reload
    /// while that setup is still there.
    @Binding var picked: [Bool: String]

    var body: some View {
        let both = !dialIn.espresso.isEmpty && !dialIn.filter.isEmpty
        GroupBox {
            VStack(alignment: .leading, spacing: 18) {
                if both {
                    title
                    block(dialIn.espresso, filter: false, heading: subhead("Espresso"))
                    block(dialIn.filter, filter: true, heading: subhead("Filter"))
                } else if !dialIn.espresso.isEmpty {
                    block(dialIn.espresso, filter: false, heading: title)
                } else {
                    block(dialIn.filter, filter: true, heading: title)
                }
            }
        }
        .groupBoxStyle(PullCardStyle())
    }

    private var title: some View {
        Text("Dial-in")
            .font(.headline)
            .foregroundStyle(Palette.text)
            .accessibilityAddTraits(.isHeader)
    }

    /// "Espresso" / "Filter", in the figure groups' heading style.
    private func subhead(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.medium))
            .foregroundStyle(Palette.muted)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func block(_ setups: [WebDialIn.Setup], filter: Bool, heading: some View) -> some View {
        if let setup = WebDialIn.current(setups, picked: picked[filter]) {
            VStack(alignment: .leading, spacing: 8) {
                if setups.count > 1 {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: 12) {
                            heading
                            Spacer(minLength: 0)
                            chip(setups, current: setup, filter: filter, lines: 1)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            heading
                            chip(setups, current: setup, filter: filter, lines: 2)
                        }
                    }
                } else {
                    heading
                }
                DialInChart(library: library, setup: setup, filter: filter, only: setups.count == 1)
                    .id("\(filter)-\(setup.label)")
            }
        }
    }

    /// The setup chip: a capsule with the current label and a chevron that
    /// opens a native menu, a checkmark on the current setup and its count
    /// underneath each. The capsule is drawn smaller than its 44 pt target.
    private func chip(_ setups: [WebDialIn.Setup], current: WebDialIn.Setup, filter: Bool, lines: Int) -> some View {
        Menu {
            ForEach(setups, id: \.label) { setup in
                Toggle(isOn: Binding(get: { setup.label == current.label }, set: { on in
                    guard on, setup.label != current.label else { return }
                    picked[filter] = setup.label
                    AccessibilityNotification.Announcement(setup.label).post()
                })) {
                    Text(setup.label)
                    Text(DialInText.count(setup.points.count, filter: filter))
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(current.label)
                    .lineLimit(lines)
                    .multilineTextAlignment(.leading)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Palette.muted)
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(Palette.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .overlay { Capsule().strokeBorder(Palette.line, lineWidth: 1) }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .fixedSize(horizontal: lines == 1, vertical: false)
        .accessibilityLabel(filter ? "Brewer, recipe and grinder" : "Grinder")
        .accessibilityValue(current.label)
        .accessibilityHint("Picks the setup the chart shows")
    }
}

/// One setup's scatter: grind on x, time on y, the axes as Pull Web draws
/// them (`DialInAxes`). Tap or drag to the nearest dot to read it below.
private struct DialInChart: View {
    let library: PullWebLibrary
    let setup: WebDialIn.Setup
    let filter: Bool
    /// The only setup: its label goes in the caption, as there's no chip.
    let only: Bool
    @State private var inspected: String?
    private static let grindLabelWidth: CGFloat = 40

    var body: some View {
        let points = setup.points
        let axes = DialInAxes(points, filter: filter)
        VStack(alignment: .leading, spacing: 6) {
            caption
            Chart(points) { point in
                let on = point.id == inspected
                PointMark(x: .value("Grind", point.grind), y: .value(filter ? "Brew time" : "Shot time", point.seconds))
                    .symbol(.circle)
                    .symbolSize(on ? 110 : 46)
                    .foregroundStyle(on ? Palette.text : Palette.text.opacity(0.62))
                    .accessibilityLabel("Grind \(point.grindText)")
                    .accessibilityValue("\(DialInText.time(point, filter: filter)), \(day(point))")
            }
            .chartXScale(domain: axes.grind, range: .plotDimension(endPadding: Self.grindLabelWidth / 2))
            .chartYScale(domain: axes.time)
            .chartXAxis {
                AxisMarks(values: axes.grindTicks) { value in
                    // Centred under its tick: Charts starts a label at the
                    // tick, so a fixed-width one starts half its width back.
                    // The plot ends that half short of the chart's edge, so
                    // a tick at the end of the range keeps its label.
                    AxisValueLabel(collisionResolution: .disabled, horizontalSpacing: -Self.grindLabelWidth / 2) {
                        if let grind = value.as(Double.self) {
                            Text(axes.grindLabel(grind)).foregroundStyle(Palette.muted)
                                .lineLimit(1)
                                .frame(width: Self.grindLabelWidth)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: axes.timeTicks) { value in
                    AxisGridLine().foregroundStyle(Palette.divider)
                    AxisValueLabel {
                        if let seconds = value.as(Double.self) {
                            Text(axes.timeLabel(seconds)).foregroundStyle(Palette.muted)
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let frame = proxy.plotFrame {
                        let plot = geometry[frame]
                        Rectangle()
                            .fill(.clear)
                            .contentShape(Rectangle())
                            .frame(width: plot.width, height: plot.height)
                            .offset(x: plot.minX, y: plot.minY)
                            .gesture(SpatialTapGesture().onEnded { tap in
                                inspect(at: tap.location, points: points, proxy: proxy)
                            })
                            .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { drag in
                                guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                                inspect(at: drag.location, points: points, proxy: proxy)
                            })
                            .onContinuousHover { phase in
                                if case .active(let location) = phase { inspect(at: location, points: points, proxy: proxy) }
                            }
                            .accessibilityHidden(true)
                    }
                }
            }
            .frame(height: 160)
            .padding(.top, 10)
            .sensoryFeedback(.selection, trigger: inspected)

            Text(points.first { $0.id == inspected }.map { DialInText.tip($0, filter: filter, day: day($0)) }
                 ?? "Tap or drag across the chart to inspect")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Palette.muted)
                .accessibilityHidden(true)
        }
    }

    /// "Grind and time seconds by grind setting · Niche Zero".
    private var caption: some View {
        let context = DialInText.context(setup, only: only).map { " · \($0)" } ?? ""
        return (Text("Grind and time").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.text)
                + Text(" \(DialInText.sub(filter: filter))\(context)").font(.footnote).foregroundStyle(Palette.dim))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func day(_ point: WebDialIn.Point) -> String {
        let calendar = library.shotCalendar
        return ShotDay<WebShot>(id: calendar.startOfDay(for: point.date), shots: []).title(calendar: calendar, now: .now)
    }

    /// The dot nearest the finger, on screen.
    private func inspect(at location: CGPoint, points: [WebDialIn.Point], proxy: ChartProxy) {
        let nearest = points.min { a, b in
            distance(a, location, proxy) < distance(b, location, proxy)
        }
        if let nearest, nearest.id != inspected { inspected = nearest.id }
    }

    private func distance(_ point: WebDialIn.Point, _ location: CGPoint, _ proxy: ChartProxy) -> CGFloat {
        guard let x = proxy.position(forX: point.grind), let y = proxy.position(forY: point.seconds) else { return .infinity }
        return hypot(x - location.x, y - location.y)
    }
}
#endif
