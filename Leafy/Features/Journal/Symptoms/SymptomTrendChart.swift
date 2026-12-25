import Accessibility
import Charts
import LeafyCore
import SwiftUI

/// Colours and point shapes per symptom, stable for a given ordered list of names. Shape + name
/// always accompany colour so it is never the only cue.
struct SymptomSeriesStyle {
    static let palette: [Color] = [.lfAccent, .lfInfo, .lfWarn, .lfDanger, .lfAsk, .lfInkMuted, .lfAccentStrong]
    static let shapes: [BasicChartSymbolShape] = [.circle, .square, .triangle, .diamond, .pentagon, .cross, .asterisk]

    var names: [String]

    func color(for name: String) -> Color {
        guard let index = names.firstIndex(of: name) else { return .lfInkMuted }
        return Self.palette[index % Self.palette.count]
    }

    func shape(for name: String) -> BasicChartSymbolShape {
        guard let index = names.firstIndex(of: name) else { return .circle }
        return Self.shapes[index % Self.shapes.count]
    }

    var colors: [Color] { names.map(color(for:)) }
    var symbolShapes: [BasicChartSymbolShape] { names.map(shape(for:)) }
}

/// Trend card: 14 / 30 days, filter chips per symptom, highest severity each day as line + points.
struct SymptomTrendCard: View {
    var logs: [SymptomLog]
    var now: Date

    @State private var days = 14
    @State private var hidden: Set<String> = []

    var body: some View {
        let points = SymptomInsights.trend(logs: logs, days: days, now: now)
        let range = SymptomInsights.window(days: days, now: now)
        let names = SymptomInsights.names(in: SymptomInsights.logs(logs, in: range))
        let style = SymptomSeriesStyle(names: names)
        let visible = points.filter { !hidden.contains($0.symptom) }

        LeafyCard {
            SectionHeader(title: "How it's been", subtitle: "Highest each day, 0 to 10") {
                Picker("Days", selection: $days) {
                    Text("14 days").tag(14)
                    Text("30 days").tag(30)
                }
                .pickerStyle(.menu)
                .tint(Color.lfInk)
                .frame(minHeight: LeafySpacing.target)
                .accessibilityLabel("Time range")
            }

            if names.isEmpty {
                Text("Nothing logged in the last \(days) days. When you log symptoms, you'll see how they change here.")
                    .font(.lfCallout)
                    .foregroundStyle(Color.lfInkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                filterChips(names: names, style: style)
                SymptomTrendChart(points: visible, names: names, style: style, range: range, days: days)
                    .frame(height: 220)
            }
        }
        .onChange(of: names) { _, newNames in
            hidden = hidden.intersection(newNames)
        }
    }

    private func filterChips(names: [String], style: SymptomSeriesStyle) -> some View {
        JournalFlowLayout(spacing: LeafySpacing.xs + 2, lineSpacing: LeafySpacing.xs + 2) {
            ForEach(names, id: \.self) { name in
                let isOn = !hidden.contains(name)
                Button {
                    if isOn { hidden.insert(name) } else { hidden.remove(name) }
                    if hidden.count == names.count { hidden.removeAll() }
                } label: {
                    HStack(spacing: 6) {
                        style.shape(for: name)
                            .fill(isOn ? style.color(for: name) : Color.lfInkGhost)
                            .frame(width: 10, height: 10)
                            .accessibilityHidden(true)
                        Text(name)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(isOn ? Color.lfInk : Color.lfInkFaint)
                            .strikethrough(!isOn, color: .lfInkFaint)
                    }
                    .padding(.horizontal, LeafySpacing.m)
                    .frame(minHeight: LeafySpacing.target)
                    .background(isOn ? Color.lfSurface3 : Color.clear, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.lfHairline, lineWidth: isOn ? 0 : 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
                .accessibilityValue(isOn ? "Shown" : "Hidden")
                .accessibilityHint(isOn ? "Hides it from the chart" : "Shows it on the chart")
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

struct SymptomTrendChart: View {
    var points: [SymptomTrendPoint]
    var names: [String]
    var style: SymptomSeriesStyle
    var range: ClosedRange<Date>
    var days: Int

    var body: some View {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: range.upperBound))
            ?? range.upperBound
        Chart(points) { point in
            LineMark(x: .value("Day", point.day, unit: .day), y: .value("Severity", point.severity))
                .foregroundStyle(by: .value("Symptom", point.symptom))
                .interpolationMethod(.monotone)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                .accessibilityHidden(true)
            PointMark(x: .value("Day", point.day, unit: .day), y: .value("Severity", point.severity))
                .foregroundStyle(by: .value("Symptom", point.symptom))
                .symbol(by: .value("Symptom", point.symptom))
                .symbolSize(60)
                .accessibilityLabel("\(point.symptom), \(point.day.formatted(.dateTime.weekday(.wide).day().month(.wide)))")
                .accessibilityValue("\(point.severity) of 10, \(Severity.word(for: point.severity))")
        }
        .chartForegroundStyleScale(domain: names, range: style.colors)
        .chartSymbolScale(domain: names, range: style.symbolShapes)
        .chartLegend(.hidden)
        .chartYScale(domain: 0...10)
        .chartXScale(domain: range.lowerBound...end)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, 5, 10]) { value in
                AxisGridLine().foregroundStyle(Color.lfHairline)
                AxisValueLabel().foregroundStyle(Color.lfInkFaint)
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: days > 14 ? 7 : 3)) { _ in
                AxisGridLine().foregroundStyle(Color.lfHairline)
                AxisValueLabel(format: .dateTime.day().month(.abbreviated)).foregroundStyle(Color.lfInkFaint)
            }
        }
        .accessibilityChartDescriptor(SymptomChartDescriptor(points: points, names: names, range: range, days: days))
    }
}

/// Audio graph + VoiceOver chart summary.
struct SymptomChartDescriptor: AXChartDescriptorRepresentable {
    var points: [SymptomTrendPoint]
    var names: [String]
    var range: ClosedRange<Date>
    var days: Int

    func makeChartDescriptor() -> AXChartDescriptor {
        let start = range.lowerBound.timeIntervalSince1970
        let end = max(range.upperBound.timeIntervalSince1970, start + 1)
        let xAxis = AXNumericDataAxisDescriptor(title: "Day", range: start...end, gridlinePositions: []) { value in
            Date(timeIntervalSince1970: value).formatted(.dateTime.day().month(.wide))
        }
        let yAxis = AXNumericDataAxisDescriptor(title: "Severity", range: 0...10, gridlinePositions: [0, 5, 10]) { value in
            "\(Int(value)) of 10"
        }
        let visibleNames = names.filter { name in points.contains { $0.symptom == name } }
        let series = visibleNames.map { name in
            AXDataSeriesDescriptor(name: name, isContinuous: true, dataPoints: points.filter { $0.symptom == name }.map {
                AXDataPoint(x: $0.day.timeIntervalSince1970, y: Double($0.severity))
            })
        }
        let summary = visibleNames.map { name -> String in
            let values = points.filter { $0.symptom == name }
            let highest = values.map(\.severity).max() ?? 0
            let latest = values.max { $0.day < $1.day }?.severity ?? 0
            return "\(name): highest \(highest), latest \(latest)"
        }.joined(separator: ". ")
        return AXChartDescriptor(title: "Symptoms, last \(days) days", summary: summary.isEmpty ? "No symptoms shown." : summary,
                                 xAxis: xAxis, yAxis: yAxis, additionalAxes: [], series: series)
    }
}
