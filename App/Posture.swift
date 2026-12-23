import SwiftUI
import simd

enum Pose: String, CaseIterable, Codable {
    case upright, back, left, right, front, unknown
    var color: Color {
        switch self {
        case .upright: .purple
        case .back: .blue
        case .left: .mint
        case .right: .orange
        case .front: .pink
        case .unknown: .gray
        }
    }
}

typealias Gravity = SIMD3<Double>

enum CaptureState: String, Codable {
    case noMotion, collecting, moving, overlap, ready, complete

    var guidance: String {
        switch self {
        case .noMotion: "Waiting for fresh motion from the H10."
        case .collecting: "Hold still while five seconds of motion arrive."
        case .moving: "Motion is unsettled. Check the strap fit and hold still."
        case .overlap: "Steady, but the angle is too close to a saved axis. Adjust your torso or restart if an earlier pose was tilted."
        case .ready: "Steady and ready to capture."
        case .complete: "All three poses saved. Right and front are estimated automatically."
        }
    }
}

struct Orientation {
    static let steps: [Pose] = [.upright, .back, .left]
    var axes = [Gravity]()

    var next: Pose? { Self.steps.dropFirst(axes.count).first }

    var saved: String {
        Self.steps.prefix(axes.count).map { $0.rawValue.capitalized }.joined(separator: " · ")
    }

    func readiness(_ samples: [Gravity], age: Double) -> CaptureState {
        guard next != nil else { return .complete }
        guard age < 3 else { return .noMotion }
        guard samples.count >= 125 else { return .collecting }
        guard let axis = Self.stable(samples) else { return .moving }
        var trial = self
        return trial.add(axis) ? .ready : .overlap
    }

    static func stable(_ samples: [Gravity]) -> Gravity? {
        guard samples.count == 125 else { return nil }
        return stableDirection(samples)
    }

    private static func stableDirection(_ samples: [Gravity]) -> Gravity? {
        guard !samples.isEmpty else { return nil }
        let mean = samples.reduce(.zero, +) / Double(samples.count)
        guard (850...1150).contains(simd_length(mean)),
              samples.allSatisfy({ simd_distance($0, mean) < 140 }) else { return nil }
        return simd_normalize(mean)
    }

    mutating func add(_ vector: Gravity) -> Bool {
        guard axes.count < 3, axes.allSatisfy({ abs(simd_dot(vector, $0)) < 0.28 }) else { return false }
        axes.append(vector)
        return true
    }

    func classify(_ samples: [Gravity]) -> Pose {
        guard samples.count == 125 else { return .unknown }
        return classifyCoveredWindow(samples)
    }

    fileprivate func classifyCoveredWindow(_ samples: [Gravity]) -> Pose {
        guard axes.count == 3, let v = Self.stableDirection(samples) else { return .unknown }
        let directions = axes + [-axes[2], -axes[1]]
        let matches = zip(Pose.allCases, directions).filter { simd_dot(v, $0.1) > 0.91 }
        return matches.count == 1 ? matches[0].0 : .unknown
    }
}

extension NightEvent {
    var vectors: [Gravity] {
        guard let xyzMG, xyzMG.count % 3 == 0 else { return [] }
        return stride(from: 0, to: xyzMG.count, by: 3).map { i in
            Gravity(Double(xyzMG[i]), Double(xyzMG[i+1]), Double(xyzMG[i+2]))
        }
    }
}

struct MotionTrack: Codable {
    var poses: [Pose]
    var savedSteps = 0
    var reusedAtSeconds: Double?
    var provisionalSeconds: Double {
        guard let reusedAtSeconds else { return 0 }
        return Double(poses.prefix(Int(reusedAtSeconds / 5)).filter { $0 != .unknown }.count) * 5
    }
    var covered = 0.0
    var longestGap = 0.0
    var duration: Double
    var valid: Double { Double(poses.filter { $0 != .unknown }.count) * 5 }

    var positionSummary: String {
        guard valid > 0 else {
            if covered == 0 { return "No motion recorded. Position unavailable." }
            return savedSteps < 3
                ? "Motion recorded, but no complete fit was confirmed. Start upright next time and wait for Position ready."
                : "Fit confirmed, but no position could be classified."
        }
        let after = Int((valid - provisionalSeconds) / 60)
        let before = Int(provisionalSeconds / 60)
        return "Position estimated after fit · \(after) min" +
            (provisionalSeconds > 0 ? "\nBefore fit · \(before) min provisional" : "")
    }

    func seconds(_ pose: Pose) -> Double {
        pose == .unknown ? duration - valid : Double(poses.filter { $0 == pose }.count) * 5
    }

    init(night: Night, events: [NightEvent]) {
        duration = night.duration
        poses = Array(repeating: .unknown, count: Int(ceil(duration / 5)))
        var orientation = Orientation()
        // Only a saved profile explicitly reused in this run can support a
        // retrospective estimate. Never backdate a new manual calibration.
        if let first = events.firstIndex(where: { ["axis","resetOrientation","reusedOrientation"].contains($0.kind) }),
           events[first].kind == "reusedOrientation" {
            let stamp = events[first].time.seconds
            var saved = Orientation()
            for event in events.dropFirst(first + 1).prefix(3) {
                guard event.kind == "axis", event.time.seconds == stamp,
                      let axis = event.vectors.first, (995...1005).contains(simd_length(axis)),
                      saved.add(simd_normalize(axis)) else { break }
            }
            if saved.next == nil {
                reusedAtSeconds = min(duration, max(0, stamp - night.start.seconds))
                orientation = saved
            }
        }
        var anchor: (source: Double, host: Double)?
        var previous: UInt64?
        var periods = [Double]()
        var samples = [Gravity]()
        var window = -1
        var lastEnd = 0.0
        var windowStart = 0.0
        var broken = false
        let nominal = 1.0 / 25

        func classifyWindow() -> Pose {
            guard window >= 0, !broken, Double(window + 1) * 5 <= duration,
                  windowStart <= Double(window) * 5 + 0.043,
                  lastEnd >= Double(window + 1) * 5 - 0.00001,
                  samples.count >= 120 else { return .unknown }
            return orientation.classifyCoveredWindow(samples)
        }

        for event in events {
            if event.kind == "reusedOrientation" {
                orientation = Orientation()
                broken = true
                continue
            }
            if event.kind == "resetOrientation" {
                orientation = Orientation()
                savedSteps = 0
                broken = true
                continue
            }
            if event.kind == "axis", let axis = event.vectors.first, simd_length(axis) > 0 {
                _ = orientation.add(simd_normalize(axis))
                savedSteps = orientation.axes.count
                broken = true
                continue
            }
            if ["disconnect", "motionGap"].contains(event.kind) {
                anchor = nil
                previous = nil
                periods.removeAll()
                broken = true
                continue
            }
            guard let ns = event.lastSampleNS, ns != previous else { continue }
            let source = Double(ns) / 1e9
            let host = event.time.seconds - night.start.seconds
            let batch = event.vectors
            guard !batch.isEmpty else { continue }
            // PMD timestamps the last vector. Estimate cadence only across adjacent
            // frames. A missing frame must leave uncovered time on the source clock.
            var spacing = nominal
            if let previous {
                let delta = Double(ns) - Double(previous)
                let period = delta / 1e9 / Double(batch.count)
                let expected = periods.isEmpty ? nominal : periods.sorted()[periods.count / 2]
                let consistent = periods.isEmpty || abs(period - expected) * Double(batch.count) < expected / 2
                if consistent && abs(period - nominal) <= nominal * 0.03 {
                    spacing = period
                    if periods.count == 9 { periods.removeFirst() }
                    periods.append(period)
                } else if delta <= 0 {
                    anchor = nil
                    periods.removeAll()
                    broken = true
                } else {
                    spacing = expected
                    if period < expected { broken = true }
                }
            }
            previous = ns
            if anchor == nil { anchor = (source, host) }
            guard let a = anchor else { continue }
            // A delayed iOS callback can deliver several queued frames. Retain
            // device time across that delay instead of moving the entire batch.
            let end = a.host + (source - a.source)
            for (i, vector) in batch.enumerated() {
                let t = end - Double(batch.count - i) * spacing
                guard t >= -0.00001, t < duration, t >= lastEnd - 0.00001 else { continue }
                let slot = Int((t + 0.00001) / 5)
                guard poses.indices.contains(slot) else { continue }
                if slot != window {
                    samples.removeAll(keepingCapacity: true)
                    window = slot
                    windowStart = t
                    broken = lastEnd < Double(slot) * 5 - 0.00001 && t > Double(slot) * 5 + 0.00001
                } else if t > lastEnd + 0.00001 {
                    broken = true
                }
                longestGap = max(longestGap, t - lastEnd)
                let limit = min(duration, t + spacing)
                covered += max(0, limit - max(lastEnd, t))
                lastEnd = limit
                samples.append(vector)
                if lastEnd >= Double(slot + 1) * 5 - 0.00001 {
                    poses[slot] = classifyWindow()
                }
            }
        }
        longestGap = max(longestGap, duration - lastEnd)
    }
}

struct NightReport: View {
    let night: Night
    let files: NightFiles
    let saveOrientation: (SavedOrientation) throws -> Void
    @State private var confirmSave = false
    @State private var saveResult = ""
    @State private var calibration: SavedOrientation?
    @State private var report: NightExport?
    @State private var document: LocalJSON?
    @State private var exporting = false
    @State private var exportFailed = false
    @State private var failed = false

    var body: some View {
        List {
            NightAudioSection(night: night, files: NightAudioFiles(files: files, nightID: night.id))
            if let report {
                let track = report.motion
                Section("Recording summary") {
                    Text(report.summary.text).bold()
                    Text("RMSSD measures beat-to-beat variability. These figures cover recorded time, including any time awake.")
                    Text(track.positionSummary)
                }
                Section {
                    Button("Export recording to Files") {
                        Task {
                            do {
                                document = try await Task.detached { [night, files] in
                                    var snapshot = report
                                    let audio = NightAudioFiles(files: files, nightID: night.id).list()
                                    snapshot.audioSegments = audio.isEmpty ? nil : audio
                                    return try LocalJSON(snapshot)
                                }.value
                                exporting = true
                            } catch { exportFailed = true }
                        }
                    }
                    if exportFailed { Text("Couldn’t export recording.") }
                    Text("RR coverage \(100 * report.rr.covered / max(1, night.duration), specifier: "%.1f")% · longest gap \(report.rr.longestGap, specifier: "%.1f") s")
                    Text("Motion coverage \(100 * track.covered / max(1, night.duration), specifier: "%.1f")%")
                }
                Section("Recorded time · torso position") {
                    Text("Calibration at finish · \(track.savedSteps) of 3 poses saved")
                    if track.savedSteps > 0 {
                        Text(Orientation.steps.prefix(track.savedSteps).map { $0.rawValue.capitalized }.joined(separator: " · "))
                    }
                    if let calibration {
                        Button("Reuse these three poses") { confirmSave = true }
                            .confirmationDialog("Wear this same H10 in the same position next time. The first H10 matching your upright angle will be linked. Saving replaces any previous calibration and keeps a separate local copy until you forget it.",
                                                isPresented: $confirmSave, titleVisibility: .visible) {
                                Button("Save for the same H10") {
                                    do {
                                        try saveOrientation(calibration)
                                        saveResult = "Saved. Start your next recording upright."
                                    } catch { saveResult = "Couldn’t save calibration." }
                                }
                            }
                        if !saveResult.isEmpty { Text(saveResult) }
                    }
                    Text("Motion \(track.covered, specifier: "%.1f") s · longest gap \(track.longestGap, specifier: "%.1f") s")
                    if let offset = track.reusedAtSeconds, track.provisionalSeconds > 0 {
                        Text("Saved fit confirmed at minute \(Int(offset / 60)). Earlier estimates use that later fit and are unverified. Lighter bands indicate estimates before confirmation.")
                        Text("Provisional estimates · \(Int(track.provisionalSeconds / 60)) min")
                    }
                    Text("Classified orientation \(100 * track.valid / max(1, track.duration), specifier: "%.1f")%")
                    Canvas { context, size in
                        let width = size.width / max(1, CGFloat(track.poses.count))
                        for (index, pose) in track.poses.enumerated() {
                            let rect = CGRect(x: CGFloat(index) * width, y: 0, width: max(width, 1), height: size.height)
                            let provisional = Double(index * 5) < (track.reusedAtSeconds ?? 0)
                            context.fill(Path(rect), with: .color(pose.color.opacity(provisional ? 0.6 : 1)))
                        }
                    }.frame(height: 30)
                    HStack {
                        Text(night.start.wall, style: .time)
                        Spacer()
                        if let end = night.end { Text(end.wall, style: .time) }
                    }
                    ForEach(Pose.allCases, id: \.self) { pose in
                        LabeledContent {
                            Text(Duration.seconds(track.seconds(pose)).formatted(.time(pattern: .hourMinuteSecond)))
                        } label: {
                            Label(pose.rawValue.capitalized, systemImage: "circle.fill").foregroundStyle(pose.color)
                        }
                    }
                    Text("Torso orientation cannot establish sleep, head position or airway obstruction. Movement, uncertain orientation and missing samples count as unknown.")
                }
                if PoseComparison.hardwareValidated {
                    Section("Stable posture · observed ranges") {
                        Text("Only uninterrupted five-minute bins in one estimated pose qualify. Ranges show variation across bins. One bin cannot show variation.")
                        ForEach(PoseComparison.groups(report.rr.windows)) { group in
                            Text("\(group.id.rawValue.capitalized) · \(group.minutes) min · \(group.bpm.lowerBound, specifier: "%.1f")–\(group.bpm.upperBound, specifier: "%.1f") bpm · RMSSD \(group.rmssd.lowerBound, specifier: "%.1f")–\(group.rmssd.upperBound, specifier: "%.1f") ms")
                        }
                    }
                }
                Section("RR quality · five-minute windows") {
                    let full = Int(night.duration / 300)
                    let valid = report.rr.windows.filter { !$0.excluded }.count
                    Text("\(valid) of \(full) full windows qualified. Partial windows are excluded.")
                    Text("Requires 95% time coverage and 95% accepted intervals. Only consecutive accepted beats contribute to RMSSD.")
                    if !PoseComparison.hardwareValidated { Text("Posture comparisons await hardware validation.") }
                    ForEach(report.rr.windows) { window in
                        VStack(alignment: .leading) {
                            Text("Minute \(window.id * 5) · \(window.covered, specifier: "%.1f") s covered")
                            if window.rejectedIntervals > 0 {
                                Text("\(window.rejectedIntervals) intervals excluded").font(.caption)
                            }
                            if let bpm = window.bpm, let rmssd = window.rmssdMS {
                                Text("\(bpm, specifier: "%.1f") bpm · RMSSD \(rmssd, specifier: "%.1f") ms")
                            } else { Text("Excluded").foregroundStyle(.secondary) }
                        }
                    }
                }
            } else if failed { Text("Couldn’t read the recording.") }
            else { ProgressView() }
        }
        .navigationTitle("Recording")
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "Recording") {
            if case .failure = $0 { exportFailed = true }
            document = nil
        }
        .task {
            do {
                let result = try await Task.detached { [night, files] in
                    let events = try files.events(night.id)
                    return (NightExport(night: night, events: events), SavedOrientation(events: events))
                }.value
                report = result.0
                calibration = result.1
            } catch { failed = true }
        }
    }
}
