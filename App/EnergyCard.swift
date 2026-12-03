import SwiftUI
import Charts

/// Energy history under the Power tile: power over the last 24 h, or kWh per day for the last week.
struct EnergyCard: View {
    /// Changes whenever a new reading is logged, so the card recomputes.
    let revision: Int
    @State private var range: Range = CommandLine.arguments.contains("--energy-week") ? .week : .day

    enum Range: String, CaseIterable, Identifiable {
        case day = "24 h", week = "7 days"
        var id: String { rawValue }
    }

    private let orange = Color(red: 1.0, green: 0.58, blue: 0.16)

    var body: some View {
        let interval = period
        let summary = EnergyLog.shared.summary(in: interval)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Energy use", systemImage: "chart.xyaxis.line")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Range", selection: $range) {
                    ForEach(Range.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("≈ \(Self.kWh(summary.kWh)) kWh")
                    .font(.system(size: 22, weight: .semibold))
                    .contentTransition(.numericText())
                Text(range == .day ? "in the last 24 hours" : "in the last 7 days")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Group {
                if summary.coveredHours < 0.05 {
                    Text("Collecting readings… the chart fills in as the AC runs.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 110)
                } else if range == .day {
                    dayChart(interval)
                } else {
                    weekChart
                }
            }
            .animation(.smooth, value: range)

            HStack(alignment: .top, spacing: 0) {
                stat("Average", summary.averageWatts.map(Self.power) ?? "–", note: "while running")
                stat("Peak", summary.peakWatts.map(Self.power) ?? "–", note: nil)
                stat("Ran", Self.hours(summary.runningHours), note: nil)
            }

            Text(coverageNote(summary))
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .id(revision)
    }

    private var period: DateInterval {
        let now = Date.now
        switch range {
        case .day:
            return DateInterval(start: now.addingTimeInterval(-24 * 3600), end: now)
        case .week:
            let start = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: now)) ?? now
            return DateInterval(start: start, end: now)
        }
    }

    // MARK: Charts

    private struct Point: Identifiable {
        let id: Int
        let date: Date
        let kW: Double
        let segment: Int
    }

    /// Readings as kW, split into segments wherever the app wasn't watching, so gaps show as gaps.
    private func points(_ interval: DateInterval) -> [Point] {
        var segment = 0
        var previous: EnergyLog.Sample?
        return EnergyLog.shared.samples(in: interval).enumerated().map { i, s in
            if let p = previous, s.t - p.t > EnergyLog.maxGap { segment += 1 }
            previous = s
            return Point(id: i, date: s.date, kW: Double(s.w) / 1000, segment: segment)
        }
    }

    private func dayChart(_ interval: DateInterval) -> some View {
        let data = points(interval)
        return Chart(data) { p in
            AreaMark(x: .value("Time", p.date), y: .value("kW", p.kW), series: .value("Run", p.segment))
                .foregroundStyle(LinearGradient(colors: [orange.opacity(0.35), orange.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.monotone)
            LineMark(x: .value("Time", p.date), y: .value("kW", p.kW), series: .value("Run", p.segment))
                .foregroundStyle(orange)
                .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round))
                .interpolationMethod(.monotone)
        }
        .chartXScale(domain: interval.start...interval.end)
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
                AxisGridLine().foregroundStyle(.quaternary)
                AxisValueLabel(format: .dateTime.hour())
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine().foregroundStyle(.quaternary)
                AxisValueLabel { if let v = value.as(Double.self) { Text("\(v, specifier: "%.1f") kW") } }
            }
        }
        .frame(height: 110)
    }

    private var weekChart: some View {
        let days = EnergyLog.shared.dailyTotals(days: 7)
        return Chart(days, id: \.day) { d in
            BarMark(x: .value("Day", d.day, unit: .day), y: .value("kWh", d.kWh), width: .ratio(0.55))
                .foregroundStyle(LinearGradient(colors: [orange, orange.opacity(0.6)], startPoint: .top, endPoint: .bottom))
                .cornerRadius(4)
        }
        .chartXAxis {
            // Each day's total sits under its bar, above the weekday letter.
            AxisMarks(values: .stride(by: .day)) { value in
                AxisValueLabel(centered: true) {
                    if let date = value.as(Date.self) {
                        let total = days.first { Calendar.current.isDate($0.day, inSameDayAs: date) }?.kWh ?? 0
                        VStack(spacing: 1) {
                            Text(total >= 0.05 ? Self.kWh(total) : "–")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text(date, format: .dateTime.weekday(.narrow))
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .chartYAxis(.hidden)
        .frame(height: 124)
    }

    // MARK: Pieces

    private func stat(_ title: String, _ value: String, note: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 13, weight: .semibold)).monospacedDigit()
            if let note { Text(note).font(.system(size: 9)).foregroundStyle(.tertiary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func coverageNote(_ s: EnergyLog.Summary) -> String {
        let covered = min(s.coveredHours, s.periodHours)
        let base = "Estimated from power readings taken every 2 min."
        guard s.periodHours > 0, covered < s.periodHours * 0.95 else { return base }
        return base + " Covers \(Self.hours(covered)) of \(Self.hours(s.periodHours)); time your Mac was asleep isn't counted."
    }

    static func kWh(_ v: Double) -> String { v < 10 ? String(format: "%.1f", v) : String(format: "%.0f", v) }
    static func power(_ w: Int) -> String { w >= 1000 ? String(format: "%.2f kW", Double(w) / 1000) : "\(w) W" }
    static func hours(_ h: Double) -> String {
        if h < 1 { return "\(Int((h * 60).rounded())) min" }
        let total = Int((h * 60).rounded())
        let whole = total / 60, minutes = total % 60
        return minutes == 0 ? "\(whole) h" : "\(whole) h \(minutes) m"
    }
}
