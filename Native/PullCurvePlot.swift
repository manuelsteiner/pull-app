#if os(iOS)
import Charts
import SwiftUI

/// One line on a curve chart. The other shot in a comparison is dashed and muted.
struct PullCurveLine: Identifiable {
    let id: String
    let label: String
    let samples: [ShotSample]
    var other = false
}

/// A moment on the shot clock: first drops, the stop, the goal. Labelled
/// markers are crema, as on Pull Web; the other shot's are muted and dotted.
struct PullCurveMarker: Identifiable {
    let id = UUID()
    let time: Double
    let label: String?
    var other = false
}

/// A single-quantity curve chart (Pull Web's `curve_chart`): weight and flow
/// each get their own, so there is one y axis and no label collides with it.
/// Marker labels sit in a strip above the gridlines, on as many rows as they
/// need, and hang left near the right edge.
struct PullCurvePlot: View {
    let title: String
    let unit: String
    let lines: [PullCurveLine]
    var markers: [PullCurveMarker] = []
    let domain: ClosedRange<Double>
    /// The label at 0 on the time axis ("drops" when aligned at first drops).
    var zeroLabel: String? = nil
    @Binding var selection: Double?
    var height: CGFloat = 180
    /// Shaded spans behind the lines: a brew's pours.
    var bands: [ClosedRange<Double>] = []
    /// The time axis labels: seconds for shots, m:ss for brews.
    var timeLabel: ((Double) -> String)? = nil
    /// "shot" or "brew", for VoiceOver.
    var subject = "shot"
    @Environment(\.pullAccent) private var accent

    private static let rowHeight: CGFloat = 15

    var body: some View {
        let scale = YScale(lines.flatMap { $0.samples.map(\.grams) })
        let labelled = markers.filter { $0.label != nil && domain.contains($0.time) }
        let rows = CGFloat(min(labelled.count, 2))
        // Room above the top gridline for the marker labels, in data units.
        let plotHeight = height - 22
        let strip = rows * Self.rowHeight + (rows > 0 ? 4 : 0)
        let headroom = strip > 0 ? (scale.top - scale.bottom) * strip / max(plotHeight - strip, 1) : 0

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold))
                Text("in \(unit)").font(.footnote).foregroundStyle(Palette.muted)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Chart {
                ForEach(Array(bands.enumerated()), id: \.offset) { _, band in
                    RectangleMark(xStart: .value("Start", band.lowerBound), xEnd: .value("End", band.upperBound),
                                  yStart: .value("Bottom", scale.bottom), yEnd: .value("Top", scale.top))
                        .foregroundStyle(accent.opacity(0.14))
                        .accessibilityHidden(true)
                }
                ForEach(markers.filter { domain.contains($0.time) }) { marker in
                    RuleMark(x: .value("Marker", marker.time),
                             yStart: .value("Bottom", scale.bottom), yEnd: .value("Top", scale.top))
                        .lineStyle(.init(lineWidth: 1, dash: marker.other ? [1, 3] : [3, 3]))
                        .foregroundStyle(marker.other ? Palette.muted.opacity(0.7) : accent)
                        .accessibilityHidden(true)
                }
                // The other shot first, so this shot's line draws on top.
                ForEach(lines.sorted { $0.other && !$1.other }) { line in
                    ForEach(Array(chartSegments(line.samples, time: \.seconds).enumerated()), id: \.offset) { index, segment in
                        ForEach(Array(segment.enumerated()), id: \.offset) { _, sample in
                            LineMark(x: .value("Time (s)", sample.seconds),
                                     y: .value("\(title) (\(unit))", sample.grams),
                                     series: .value("Series", "\(line.id)-\(index)"))
                                .interpolationMethod(.monotone)
                                .lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round,
                                                 dash: line.other ? [5, 3] : []))
                                .foregroundStyle(line.other ? Palette.muted : Palette.text)
                        }
                    }
                }
                if let selection, domain.contains(selection) {
                    RuleMark(x: .value("Selected", selection),
                             yStart: .value("Bottom", scale.bottom), yEnd: .value("Top", scale.top))
                        .foregroundStyle(Palette.muted.opacity(0.6))
                        .accessibilityHidden(true)
                    ForEach(lines) { line in
                        if let sample = nearest(line.samples, to: selection) {
                            PointMark(x: .value("Selected", sample.seconds), y: .value("Value", sample.grams))
                                .symbolSize(36)
                                .foregroundStyle(line.other ? Palette.muted : Palette.text)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            .chartXScale(domain: domain)
            .chartYScale(domain: scale.bottom...(scale.top + headroom))
            .chartXAxis {
                AxisMarks(values: timeLabel == nil ? TimeTicks(domain).values : TimeTicks(clock: domain).values) { value in
                    AxisGridLine().foregroundStyle(Palette.line.opacity(0.6))
                    AxisValueLabel {
                        if let seconds = value.as(Double.self) {
                            Text(abs(seconds) < 0.001 ? (zeroLabel ?? timeLabel?(0) ?? "0")
                                 : timeLabel?(seconds) ?? seconds.formatted(.number.precision(.fractionLength(0))))
                                .foregroundStyle(Palette.muted)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: scale.ticks) { value in
                    AxisGridLine().foregroundStyle(Palette.line)
                    AxisValueLabel {
                        if let number = value.as(Double.self) {
                            Text(number.formatted(.number.precision(.fractionLength(scale.digits))))
                                .foregroundStyle(Palette.muted)
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let frame = proxy.plotFrame {
                        let plot = geometry[frame]
                        ZStack(alignment: .topLeading) {
                            ForEach(placed(labelled, proxy: proxy, plot: plot)) { label in
                                Text(label.text)
                                    .font(.caption2)
                                    .foregroundStyle(accent)
                                    .fixedSize()
                                    .frame(width: label.width, alignment: label.hangsLeft ? .trailing : .leading)
                                    .position(x: label.center, y: plot.minY + 2 + Self.rowHeight * (CGFloat(label.row) + 0.5))
                                    .accessibilityHidden(true)
                            }
                            Rectangle()
                                .fill(.clear)
                                .contentShape(Rectangle())
                                .frame(width: plot.width, height: plot.height)
                                .offset(x: plot.minX, y: plot.minY)
                                .gesture(SpatialTapGesture().onEnded { tap in
                                    select(at: tap.location.x, proxy: proxy)
                                })
                                .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { drag in
                                    guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                                    select(at: drag.location.x, proxy: proxy)
                                })
                                .onContinuousHover { phase in
                                    switch phase {
                                    case .active(let point): select(at: point.x, proxy: proxy)
                                    case .ended: break
                                    }
                                }
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            .frame(height: height)
            .accessibilityElement()
            .accessibilityLabel("\(title) over the \(subject), in \(unit)")
            .accessibilityValue(summary)
        }
    }

    private var summary: String {
        lines.compactMap { line in
            guard let last = line.samples.last else { return nil }
            let value = last.grams.formatted(.number.precision(.fractionLength(1)))
            return lines.count > 1 ? "\(line.label): ends at \(value) \(unit)" : "Ends at \(value) \(unit)"
        }
        .joined(separator: ", ")
    }

    private func select(at x: CGFloat, proxy: ChartProxy) {
        let clamped = min(max(x, 0), proxy.plotSize.width)
        guard let time: Double = proxy.value(atX: clamped) else { return }
        selection = min(max(time, domain.lowerBound), domain.upperBound)
    }

    private struct PlacedLabel: Identifiable {
        let id: UUID
        let text: String
        let center: CGFloat
        let width: CGFloat
        let row: Int
        let hangsLeft: Bool
    }

    /// Greedy rows: a label takes the first row where it overlaps nothing;
    /// past the last row it shares the last.
    private func placed(_ markers: [PullCurveMarker], proxy: ChartProxy, plot: CGRect) -> [PlacedLabel] {
        var rows: [[ClosedRange<CGFloat>]] = [[], []]
        return markers.sorted { $0.time < $1.time }.compactMap { marker in
            guard let text = marker.label, let x = proxy.position(forX: marker.time) else { return nil }
            let width = CGFloat(text.count) * 6 + 2
            let lineX = plot.minX + x
            let hangsLeft = lineX + 4 + width > plot.maxX
            let start = hangsLeft ? lineX - 4 - width : lineX + 4
            let span = (start - 3)...(start + width + 3)
            let row = rows.firstIndex { $0.allSatisfy { !$0.overlaps(span) } } ?? rows.count - 1
            rows[row].append(span)
            return PlacedLabel(id: marker.id, text: text, center: start + width / 2, width: width,
                               row: row, hangsLeft: hangsLeft)
        }
    }

    private func nearest(_ samples: [ShotSample], to time: Double) -> ShotSample? {
        guard let first = samples.first, let last = samples.last,
              time >= first.seconds - 0.5, time <= last.seconds + 0.5 else { return nil }
        return samples.min { abs($0.seconds - time) < abs($1.seconds - time) }
    }
}

/// The value of each line at `time`, for the readout under a chart.
func pullCurveValue(_ samples: [ShotSample], at time: Double) -> Double? {
    guard let first = samples.first, let last = samples.last,
          time >= first.seconds - 0.5, time <= last.seconds + 0.5 else { return nil }
    return samples.min { abs($0.seconds - time) < abs($1.seconds - time) }?.grams
}

/// Pull Web's y axis: about three steps of 1, 2 or 5 × 10ⁿ, from zero
/// unless the curve dips clearly below it.
private struct YScale {
    let bottom: Double
    let top: Double
    let ticks: [Double]
    let digits: Int

    init(_ values: [Double]) {
        let low = values.min().map { min($0, 0) } ?? 0
        let high = max(values.max() ?? 1, low + 1)
        let step = niceStep(high - low, count: 3)
        let floor = low > -0.25 * step ? 0 : (low / step).rounded(.down) * step
        bottom = floor
        top = (high / step).rounded(.up) * step
        ticks = Array(stride(from: bottom, through: top + step / 1000, by: step))
        digits = step < 1 ? 1 : 0
    }
}

/// About five whole-second ticks across the domain, always through 0.
private struct TimeTicks {
    let values: [Double]

    init(_ domain: ClosedRange<Double>) {
        let step = niceStep(domain.upperBound - domain.lowerBound, count: 5)
        let first = (domain.lowerBound / step).rounded(.up) * step
        values = Array(stride(from: first, through: domain.upperBound + step / 1000, by: step))
    }

    /// On the clock (m:ss): every 15 s, 30 s, minute, 2, 5 or 10 minutes.
    init(clock domain: ClosedRange<Double>) {
        let raw = max(domain.upperBound - domain.lowerBound, 1) / 5
        let step = [15.0, 30, 60, 120, 300, 600].first { $0 >= raw } ?? 600
        let first = (domain.lowerBound / step).rounded(.up) * step
        values = Array(stride(from: first, through: domain.upperBound + 0.001, by: step))
    }
}

private func niceStep(_ range: Double, count: Double) -> Double {
    let raw = max(range, 0.001) / count
    let magnitude = pow(10, floor(log10(raw)))
    return [1.0, 2, 5, 10].map { $0 * magnitude }.first { $0 >= raw } ?? 10 * magnitude
}
#endif
