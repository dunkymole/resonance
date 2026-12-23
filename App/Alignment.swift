import Foundation

struct RRWindow: Codable, Identifiable {
    var id: Int
    var covered = 0.0
    var excluded = false
    var rejectedIntervals = 0
    var adjacentPairs = 0
    var bpm: Double?
    var rmssdMS: Double?
    var stablePose: Pose?
}

struct RRTrack: Codable {
    private struct Batch {
        let ticks: [Int]
        let elapsed: Double
        let offset: Double
        let slot: Int
    }

    var windows: [RRWindow]
    var covered = 0.0
    var longestGap = 0.0
    var rejected = 0

    init(night: Night, events: [NightEvent], motion: MotionTrack) {
        let duration = night.duration
        windows = (0..<Int(ceil(duration / 300))).map { RRWindow(id: $0) }
        var sums = Array(repeating: 0.0, count: windows.count)
        var counts = Array(repeating: 0, count: windows.count)
        var squared = Array(repeating: 0.0, count: windows.count)
        var lastEnd = 0.0
        var lastArrival: Double?
        var run = [Batch]()
        var elapsed = 0.0

        func processRun() {
            guard !run.isEmpty else { return }
            var previous: (interval: Double, slot: Int)?
            var anchor = run[0].offset
            var priorMedian: Double?
            for (i, batch) in run.enumerated() {
                // The newest beat precedes its HRS notification by a variable amount.
                // Filter arrival offsets only. Never smooth the RR values themselves.
                let offsets = run[max(0, i-4)...min(run.count-1, i+4)].map(\.offset).sorted()
                let median = offsets[offsets.count / 2]
                let step = priorMedian.map { abs(median - $0) > 0.75 } ?? false
                priorMedian = median
                if step || abs(median - anchor) > 0.75 || abs(batch.offset - anchor) > 1.5 {
                    previous = nil
                    anchor = median
                }
                if step || abs(batch.offset - median) > 1.5 {
                    windows[batch.slot].excluded = true
                    previous = nil
                    anchor = batch.offset
                }
                var start = batch.elapsed + anchor
                for ticks in batch.ticks {
                    let interval = Double(ticks) / 1024
                    let end = start + interval
                    defer { start = end }
                    guard end > 0, start < duration else { previous = nil; continue }
                    let first = max(0, Int(start / 300))
                    let last = max(first, min(windows.count - 1, Int(end.nextDown / 300)))
                    guard (0.3...2.0).contains(interval),
                          previous.map({ abs(interval - $0.interval) <= 0.2 * $0.interval }) ?? true else {
                        rejected += 1
                        windows[first].rejectedIntervals += 1
                        previous = nil
                        continue
                    }
                    let lower = max(lastEnd, start)
                    let upper = min(duration, end)
                    guard upper > lower else { previous = nil; continue }
                    longestGap = max(longestGap, lower - lastEnd)
                    covered += upper - lower
                    for index in first...last {
                        let clipped = min(upper, Double(index + 1) * 300) - max(lower, Double(index) * 300)
                        windows[index].covered += max(0, clipped)
                    }
                    let whole = first == last && start >= 0 && end <= duration && start >= lastEnd - 0.00001
                    lastEnd = upper
                    guard whole else { previous = nil; continue }
                    counts[first] += 1
                    sums[first] += interval
                    if let previous, previous.slot == first {
                        let difference = interval - previous.interval
                        squared[first] += difference * difference
                        windows[first].adjacentPairs += 1
                    }
                    previous = (interval, first)
                }
            }
            run.removeAll(keepingCapacity: true)
            elapsed = 0
        }

        for event in events where ["rr","invalidRR","disconnect"].contains(event.kind) {
            let arrival = event.time.seconds - night.start.seconds
            guard arrival >= 0, arrival <= duration, !windows.isEmpty else { continue }
            let slot = min(windows.count - 1, Int(arrival / 300))
            if let lastArrival, arrival - lastArrival > 3 {
                processRun()
                for i in Int(lastArrival / 300)...slot { windows[i].excluded = true }
            }
            guard event.kind == "rr", event.contact != false, arrival > (lastArrival ?? -.infinity),
                  let ticks = event.ticks else {
                processRun()
                rejected += 1
                windows[slot].excluded = true
                lastArrival = max(arrival, lastArrival ?? arrival)
                continue
            }
            lastArrival = arrival
            guard !ticks.isEmpty else { continue }
            let sum = ticks.reduce(0.0) { $0 + Double($1) / 1024 }
            run.append(Batch(ticks: ticks, elapsed: elapsed, offset: arrival - elapsed - sum, slot: slot))
            elapsed += sum
        }
        processRun()
        longestGap = max(longestGap, duration - lastEnd)
        for i in windows.indices {
            let pairs = windows[i].adjacentPairs
            let total = counts[i] + windows[i].rejectedIntervals
            guard !windows[i].excluded, Double(i + 1) * 300 <= duration,
                  windows[i].covered >= 285, pairs > 0, counts[i] * 100 >= total * 95 else {
                windows[i].excluded = true
                continue
            }
            windows[i].bpm = 60 * Double(counts[i]) / sums[i]
            windows[i].rmssdMS = 1000 * sqrt(squared[i] / Double(pairs))
            guard Double(i * 300) >= (motion.reusedAtSeconds ?? 0) else { continue }
            let poses = Set(motion.poses[(i * 60)..<((i + 1) * 60)])
            if poses.count == 1, let pose = poses.first, pose != .unknown { windows[i].stablePose = pose }
        }
    }
}

struct NightSummary {
    let usable: Int
    let full: Int
    let bpm: Double?
    let rmssd: Double?

    init(windows: [RRWindow], duration: Double) {
        full = Int(duration / 300)
        let count = full
        let valid = windows.filter { !$0.excluded && $0.id < count && $0.bpm != nil && $0.rmssdMS != nil }
        usable = valid.count
        func median(_ values: [Double]) -> Double? {
            guard !values.isEmpty else { return nil }
            let sorted = values.sorted()
            return (sorted[(sorted.count - 1)/2] + sorted[sorted.count/2]) / 2
        }
        bpm = median(valid.compactMap(\.bpm))
        rmssd = median(valid.compactMap(\.rmssdMS))
    }

    var text: String {
        let quality = "\(usable) of \(full) full five-minute windows usable"
        guard let bpm, let rmssd else { return "No usable heart measurements · " + quality }
        return String(format: "Medians · %.1f bpm · RMSSD %.1f ms\n", bpm, rmssd) + quality
    }
}

struct NightExport: Codable {
    var summary: NightSummary { NightSummary(windows: rr.windows, duration: night.duration) }

    var schema = 2
    var provenance = "Optional microphone segment metadata gives filename, wall/monotonic start and encoded duration; audio files are exported separately. Audio boundary and interruption events are not clinical events. Polar HRS RR ticks (1/1024 s), contact absent if unsupported. H10 PMD ACC xyz mg at 25 Hz, final source ns per batch. Stamp wall = Unix ms, seconds = host monotonic. RR times estimated from arrival. Pose bins = 5 s, RR bins = 300 s from start. Missing metrics excluded. Unknown pose includes gaps. Axis events are calibration vectors. Before reusedAtSeconds, positions use a later fit and are provisional. RR uses contiguous accepted pairs only and 95% time and interval coverage."
    var night: Night
    var events: [NightEvent]
    var motion: MotionTrack
    var rr: RRTrack
    var audioSegments: [NightAudioSegment]?

    init(night: Night, events: [NightEvent], audioSegments: [NightAudioSegment]? = nil) {
        self.night = night
        self.events = events
        self.audioSegments = audioSegments
        motion = MotionTrack(night: night, events: events)
        rr = RRTrack(night: night, events: events, motion: motion)
    }
}

// Keep the comparison UI gated until the timed on-body sequence has been reviewed.
struct PoseComparison: Identifiable {
    static let hardwareValidated = false
    let id: Pose
    let minutes: Int
    let bpm: ClosedRange<Double>
    let rmssd: ClosedRange<Double>

    static func groups(_ windows: [RRWindow]) -> [PoseComparison] {
        Pose.allCases.compactMap { pose in
            guard pose != .unknown else { return nil }
            let valid = windows.filter { !$0.excluded && $0.stablePose == pose }
            let rates = valid.compactMap(\.bpm)
            let variability = valid.compactMap(\.rmssdMS)
            guard let low = rates.min(), let high = rates.max(),
                  let lower = variability.min(), let upper = variability.max() else { return nil }
            return PoseComparison(id: pose, minutes: valid.count * 5,
                                  bpm: low...high, rmssd: lower...upper)
        }
    }
}
