import Foundation

/// A history of the AC's power readings, kept by the menu bar app, used to estimate energy use (kWh).
///
/// LG only reports the live power draw (watts), not any history or totals, so every reading the app takes
/// is saved here (about one every 2 minutes while the AC is on). Energy is the area under those readings.
/// Stretches with no readings (Mac asleep, app quit, AC offline) are left out rather than guessed.
final class EnergyLog: @unchecked Sendable {
    static let shared = EnergyLog()

    struct Sample: Codable, Equatable, Sendable {
        var t: TimeInterval   // seconds since 1970
        var w: Int            // watts; 0 = AC off
        var date: Date { Date(timeIntervalSince1970: t) }
    }

    /// Readings further apart than this aren't joined up (the app wasn't watching in between).
    static let maxGap: TimeInterval = 15 * 60
    private static let keepFor: TimeInterval = 8 * 24 * 3600

    private let lock = NSLock()
    private let url: URL
    private var cache: [Sample]?

    private init() {
        let fm = FileManager.default
        let base = AppConfig.appGroup.flatMap { fm.containerURL(forSecurityApplicationGroupIdentifier: $0) }
            ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Library/Application Support/AC Remote", isDirectory: true)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent("energy-log.json")
    }

    // MARK: Writing

    func record(watts: Int, at date: Date = .now) {
        lock.lock(); defer { lock.unlock() }
        var samples = loadLocked()
        let sample = Sample(t: date.timeIntervalSince1970, w: max(0, watts))
        // Readings closer than 60 s add nothing but size: keep the newer one.
        if let last = samples.last, sample.t - last.t < 60 {
            samples[samples.count - 1] = sample
        } else {
            samples.append(sample)
        }
        let cutoff = date.timeIntervalSince1970 - Self.keepFor
        if let first = samples.first, first.t < cutoff { samples.removeAll { $0.t < cutoff } }
        cache = samples
        if let data = try? JSONEncoder().encode(samples) { try? data.write(to: url, options: .atomic) }
    }

    // MARK: Reading

    func samples(in interval: DateInterval) -> [Sample] {
        lock.lock(); defer { lock.unlock() }
        let (a, b) = (interval.start.timeIntervalSince1970, interval.end.timeIntervalSince1970)
        return loadLocked().filter { $0.t >= a && $0.t <= b }
    }

    struct Summary: Equatable, Sendable {
        var kWh: Double = 0
        var averageWatts: Int?          // while running
        var peakWatts: Int?
        var runningHours: Double = 0
        var coveredHours: Double = 0    // how much of the period had readings
        var periodHours: Double = 0
        var lastReading: Date?
    }

    func summary(in interval: DateInterval) -> Summary {
        Self.summarize(samples(in: interval), period: interval)
    }

    /// kWh for each calendar day, oldest first, ending today.
    func dailyTotals(days: Int, calendar: Calendar = .current) -> [(day: Date, kWh: Double, coveredHours: Double)] {
        let today = calendar.startOfDay(for: .now)
        return (0..<days).reversed().compactMap { back in
            guard let start = calendar.date(byAdding: .day, value: -back, to: today),
                  let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
            let s = summary(in: DateInterval(start: start, end: min(end, .now)))
            return (start, s.kWh, s.coveredHours)
        }
    }

    static func summarize(_ samples: [Sample], period: DateInterval) -> Summary {
        var out = Summary(periodHours: period.duration / 3600, lastReading: samples.last?.date)
        var wattSeconds = 0.0, runningSeconds = 0.0
        for (a, b) in zip(samples, samples.dropFirst()) {
            let dt = b.t - a.t
            guard dt > 0, dt <= maxGap else { continue }
            wattSeconds += Double(a.w + b.w) / 2 * dt
            out.coveredHours += dt / 3600
            if a.w > 0 && b.w > 0 { runningSeconds += dt } else if a.w > 0 || b.w > 0 { runningSeconds += dt / 2 }
        }
        out.kWh = wattSeconds / 3_600_000
        out.runningHours = runningSeconds / 3600
        let running = samples.map(\.w).filter { $0 > 0 }
        out.peakWatts = running.max()
        if runningSeconds > 0 { out.averageWatts = Int(wattSeconds / runningSeconds) }
        return out
    }

    /// Preview-window demo only: a made-up week of readings, kept in memory and never saved.
    func useDemoData() {
        lock.lock(); defer { lock.unlock() }
        var samples: [Sample] = []
        let now = Date.now.timeIntervalSince1970
        var t = now - 7 * 24 * 3600
        while t <= now {
            let hour = Calendar.current.component(.hour, from: Date(timeIntervalSince1970: t))
            let on = hour >= 12 || hour < 2          // runs from noon until 2 am
            let asleep = hour >= 3 && hour < 7         // Mac asleep: no readings
            if !asleep {
                let w = on ? Int(820 + 260 * (0.5 + 0.5 * sin(t / 1900)) + Double.random(in: -40...40)) : 0
                samples.append(Sample(t: t, w: w))
            }
            t += on ? 120 : 300
        }
        cache = samples
    }

    private func loadLocked() -> [Sample] {
        if let cache { return cache }
        let loaded = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([Sample].self, from: $0) } ?? []
        cache = loaded.sorted { $0.t < $1.t }
        return cache ?? []
    }
}
