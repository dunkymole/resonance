import Foundation

struct PracticePace: Codable {
    let rate: Double
    let tested: Int?
    static let range = 30...70
    static let guide = 5

    // Practice only. A missing historical split gives a neutral control centre.
    var knownSplit: Int? { tested.flatMap { Self.range.contains($0) ? $0 : nil } }
    var limits: ClosedRange<Int> {
        let centre = knownSplit ?? 50
        let radius = 2 * Self.guide
        return max(Self.range.lowerBound,centre-radius)...min(Self.range.upperBound,centre+radius)
    }
    func bounded(_ proposed: Int) -> Int {
        min(limits.upperBound,max(limits.lowerBound,proposed))
    }
    func offersRecheck(_ percent: Int) -> Bool {
        guard let knownSplit else { return true }
        return abs(bounded(percent) - knownSplit) > Self.guide
    }

    func pattern(_ percent: Int) -> [Double] {
        let cycle = 60 / rate
        let inhale = cycle * Double(percent) / 100
        return [inhale, 0, cycle - inhale, 0]
    }

    var neighbors: [Double] { [rate + 0.5, rate, rate - 0.5] }

    static func recover(rate: Double, pattern: [Double]?) -> Int? {
        guard let p = pattern, p.count == 4, p[1] == 0, p[3] == 0,
              rate > 0, abs(p[0]+p[2]-60/rate) < 0.000001 else { return nil }
        let pct = p[0] * rate * 100 / 60
        guard Double(range.lowerBound)...Double(range.upperBound) ~= pct.rounded(), abs(pct.rounded()-pct) < 0.000001 else { return nil }
        return Int(pct.rounded())
    }

    static func plan(_ core: Core, rates: [Double]?, percent: Int) -> [Row] {
        let args: [Any] = rates.map { [$0] } ?? []
        guard range.contains(percent), let rows = core.call("plan",args)?.toArray() as? [Row] else { return [] }
        return rows.map { row in
            guard let rate = row["rate"] as? Double else { return row }
            var stage = row
            stage["pattern"] = PracticePace(rate:rate,tested:percent).pattern(percent)
            stage["inhalePercent"] = percent
            return stage
        }
    }
}

/// Only decode fields used by the shared comparison. Raw strap packets stay out of the view state.
struct CalibrationReview {
    private struct Trial: Codable {
        struct Analysis: Codable {
            let eligible: Bool
            let amplitude: Double?
            let concentration: Double?
            let coverage: Double?
        }
        let rate: Double?
        let pattern: [Double]?
        let inhalePercent: Int?
        let outcome: String
        let analysis: Analysis?
    }

    private struct Record: Codable {
        let recheckRate: Double?
        let localDay: String?
        let started: String
        let stages: [Trial]
        let ratings: [String:Int]

        var day: String { localDay ?? String(started.prefix(10)) }
        var split: Int? {
            let values = stages.filter { $0.rate != nil }.map { trial -> Int? in
                guard let rate = trial.rate else { return nil }
                let recovered = PracticePace.recover(rate:rate, pattern:trial.pattern)
                if let pct = trial.inhalePercent {
                    guard PracticePace.range.contains(pct), trial.pattern == nil || recovered == pct else { return nil }
                    return pct
                }
                return recovered
            }
            return Set(values).count == 1 ? values.first ?? nil : nil
        }
        var completedTrial: Bool {
            stages.contains { $0.rate != nil && $0.outcome == "completed" }
                && !stages.contains { ["active","pending"].contains($0.outcome) }
        }
    }

    let split: Int?
    let recheckRate: Double?
    let days: [String]
    let summary: String
    let details: [String]
    let rate: Double?
    let repeatedLeader: Double?
    let choices: [Double]
    var initialRate: Double? {
        guard recheckRate == nil else { return nil }
        return rate ?? repeatedLeader ?? choices.first
    }
    let repeatRates: [Double]

    static func load(files: [URL]) async throws -> CalibrationReview {
        // Session.refresh supplies newest first. As on the web, take one session per local day.
        var pair: [Record] = []
        for url in files {
            try Task.checkCancellation()
            let record = try JSONDecoder().decode(Record.self,from:Data(contentsOf:url))
            guard record.completedTrial, !pair.contains(where: { $0.day == record.day }) else { continue }
            if let latest = pair.first, latest.split != record.split || latest.recheckRate != record.recheckRate { continue }
            pair.append(record)
            if pair.count == 2 { break }
        }
        let history = try JSONSerialization.jsonObject(with:JSONEncoder().encode(pair))
        let core = Core()
        guard let report = core.call("compare",[history,true])?.toDictionary(),
              let text = report["text"] as? String else { throw CocoaError(.fileReadCorruptFile) }
        let lines = text.components(separatedBy:"\n")
        let rate = report["rate"] as? Double
        let split = pair.first?.split
        // The shared web summary assumes equal phases.
        let summary = rate.map { "Suggested pace · \($0.formatted()) breaths/min" } ?? (lines.first ?? "")
        return CalibrationReview(split:split,recheckRate:pair.first?.recheckRate,days:pair.map(\.day),summary:summary,
                                 details:Array(lines.dropFirst()),rate:rate,
                                 repeatedLeader:report["leader"] as? Double,
                                 choices:report["choices"] as? [Double] ?? [],
                                 repeatRates:report["retest"] as? [Double] ?? [])
    }
}
