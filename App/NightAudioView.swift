import SwiftUI
import AVFoundation
import Accelerate

struct NightAudioSection: View {
    let night: Night
    let files: NightAudioFiles

    var body: some View {
        Section("Sleep sounds") {
            if files.exists {
                NavigationLink {
                    NightAudioLibrary(night: night, files: files)
                } label: {
                    Label("Listen and share sleep audio", systemImage: "waveform")
                }
                .accessibilityIdentifier("sleepAudioLibrary")
            } else {
                Text("No microphone audio is saved for this night.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct NightAudioLibrary: View {
    let night: Night
    let files: NightAudioFiles
    @State private var segments = [NightAudioSegment]()
    @State private var loaded = false
    @State private var confirmDelete = false
    @State private var deleteFailed = false
    @State private var hasAudioFiles = false

    var body: some View {
        List {
            Section {
                if !loaded {
                    ProgressView()
                } else if segments.isEmpty {
                    Text("No playable microphone recording is saved for this night.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("\(segments.count) audio segments · \(Duration.seconds(segments.compactMap(\.duration).reduce(0, +)).formatted(.time(pattern: .hourMinuteSecond))) recorded")
                        .font(.subheadline).bold()
                    Text("Continuous local audio in up to 10-minute files. Gaps can occur at boundaries or after interruptions. Open a segment to listen, scrub and share an example. Audio alone cannot establish sleep apnoea.")
                        .font(.caption)
                }
            }
            if !segments.isEmpty {
                Section("Audio segments") {
                    ForEach(segments) { segment in
                        NavigationLink {
                            NightAudioPlayerView(night: night, segment: segment, file: files.file(segment))
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(segment.start.wall.formatted(.dateTime.hour().minute().second()))
                                    .font(.headline)
                                Text("+" + Duration.seconds(segment.offset(in: night)).formatted(.time(pattern: .hourMinuteSecond)) +
                                     " from start · " + Duration.seconds(segment.duration ?? 0).formatted(.time(pattern: .minuteSecond)))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("sleepAudioSegment")
                    }
                }
            }
            if hasAudioFiles {
                Section {
                    Button("Delete sleep audio only", role: .destructive) { confirmDelete = true }
                        .confirmationDialog("Permanently delete the microphone audio for this night? Heart and motion recordings will be kept.",
                                            isPresented: $confirmDelete, titleVisibility: .visible) {
                            Button("Delete sleep audio", role: .destructive) {
                                do {
                                    try FileManager.default.removeItem(at: files.directory)
                                    segments = []
                                    hasAudioFiles = false
                                } catch { deleteFailed = true }
                            }
                        }
                    if deleteFailed { Text("Couldn’t delete the sleep audio.").foregroundStyle(.red) }
                }
            }
        }
        .navigationTitle("Sleep sounds")
        .task {
            let audioFiles = files
            segments = await Task.detached { audioFiles.list() }.value
            hasAudioFiles = audioFiles.exists
            loaded = true
        }
    }
}

private final class NightAudioPlayer: ObservableObject {
    @Published var duration: TimeInterval = 0
    @Published var position: TimeInterval = 0
    @Published var playing = false
    @Published var error = ""
    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var active = false

    func load(_ file: URL) {
        do {
            player = try AVAudioPlayer(contentsOf: file)
            duration = player?.duration ?? 0
        } catch { self.error = "Couldn’t open this audio segment." }
    }

    func toggle() {
        guard let player else { return }
        if player.isPlaying { player.pause(); playing = false; return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            active = true
            if position >= duration { seek(0) }
            guard player.play() else { throw CocoaError(.fileReadUnknown) }
            playing = true
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                guard let self, let player = self.player else { return }
                if self.playing && !player.isPlaying { self.playing = false; self.position = self.duration }
                else if self.playing { self.position = player.currentTime }
            }
        } catch { self.error = "Audio playback couldn’t start." }
    }

    func pause() {
        player?.pause()
        playing = false
    }

    func seek(_ value: TimeInterval) {
        position = min(duration, max(0, value))
        player?.currentTime = position
    }

    func stop() {
        player?.stop()
        timer?.invalidate()
        timer = nil
        playing = false
        if active {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            active = false
        }
    }

    deinit { stop() }
}

struct NightAudioPlayerView: View {
    let night: Night
    let segment: NightAudioSegment
    let file: URL
    @StateObject private var player = NightAudioPlayer()
    @State private var clip: URL?
    @State private var preparing = false
    @State private var error = ""
    @State private var loudness = [Float]()
    @State private var analysing = true

    private var now: Date { segment.start.wall.addingTimeInterval(player.position) }

    var body: some View {
        List {
            Section("Playback") {
                Text(now.formatted()).font(.headline)
                Text("Night offset " + Duration.seconds(segment.offset(in: night) + player.position).formatted(.time(pattern: .hourMinuteSecond)))
                    .foregroundStyle(.secondary)
                if !loudness.isEmpty {
                    Canvas { context, size in
                        let column = size.width / Double(loudness.count)
                        for (index, level) in loudness.enumerated() {
                            let height = size.height * CGFloat(level)
                            let rect = CGRect(x: CGFloat(index) * column,
                                              y: (size.height - height) / 2,
                                              width: max(column, 0.5), height: max(height, 1))
                            context.fill(Path(rect), with: .color(.secondary))
                        }
                        let x = size.width * (player.position / max(1, player.duration))
                        context.fill(Path(CGRect(x: x, y: 0, width: 2, height: size.height)), with: .color(.accentColor))
                    }
                    .frame(height: 48)
                    .accessibilityLabel("Relative audio loudness")
                    Text("Loudness overview helps find louder sounds; it is not a snore or apnoea detector.")
                        .font(.caption)
                    let moments = NightAudioExport.louderMoments(loudness, duration: player.duration)
                    if !moments.isEmpty {
                        Text("Jump to louder moments").font(.caption).bold()
                        HStack {
                            ForEach(moments, id: \.self) { offset in
                                Button(Duration.seconds(offset).formatted(.time(pattern: .minuteSecond))) {
                                    player.seek(max(0, offset - 3))
                                }.buttonStyle(.borderless)
                            }
                        }
                    }
                } else if analysing {
                    ProgressView("Preparing loudness overview")
                }
                Slider(value: Binding(get: { player.position }, set: { player.seek($0) }), in: 0...max(1, player.duration))
                    .disabled(player.duration <= 0)
                    .accessibilityLabel("Audio position")
                HStack {
                    Text(Duration.seconds(player.position).formatted(.time(pattern: .minuteSecond)))
                    Spacer()
                    Text(Duration.seconds(player.duration).formatted(.time(pattern: .minuteSecond)))
                }.font(.caption.monospacedDigit())
                HStack {
                    Spacer()
                    Button { player.seek(player.position - 15) } label: {
                        Image(systemName: "gobackward.15").font(.title2)
                    }.accessibilityLabel("Back 15 seconds")
                    Spacer()
                    Button { player.toggle() } label: {
                        Label(player.playing ? "Pause" : "Play", systemImage: player.playing ? "pause.fill" : "play.fill")
                            .font(.headline)
                    }.accessibilityIdentifier("sleepAudioPlay")
                    Spacer()
                    Button { player.seek(player.position + 15) } label: {
                        Image(systemName: "goforward.15").font(.title2)
                    }.accessibilityLabel("Forward 15 seconds")
                    Spacer()
                }.buttonStyle(.borderless).disabled(player.duration <= 0)
                if !player.error.isEmpty { Text(player.error).foregroundStyle(.red) }
            }
            Section("Share with clinician") {
                Text("Choose a sound to share. Scrub to its start, then prepare the following 30 seconds as an M4A clip, or share the entire segment. Nothing is sent until you choose a share destination.")
                    .font(.caption)
                Button("Prepare 30-second clip from here") {
                    player.pause()
                    guard let range = segment.clipRange(from: player.position, playableDuration: player.duration) else { return }
                    preparing = true
                    error = ""
                    clip = nil
                    let date = segment.start.wall.addingTimeInterval(range.lowerBound)
                    Task {
                        do { clip = try await NightAudioExport.clip(file, range: range, start: date, zone: segment.start.zone) }
                        catch { self.error = "Couldn’t prepare the clip." }
                        preparing = false
                    }
                }.disabled(preparing || player.position >= player.duration)
                if preparing { ProgressView() }
                if let clip { ShareLink(item: clip) { Label("Share prepared clip", systemImage: "square.and.arrow.up") } }
                ShareLink(item: file) { Label("Share entire segment", systemImage: "square.and.arrow.up") }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Sleep audio")
        .task {
            player.load(file)
            let asset = file
            loudness = await Task.detached(priority: .utility) { NightAudioExport.overview(asset) }.value
            analysing = false
        }
        .onDisappear { player.stop() }
    }
}

enum NightAudioExport {
    // Bounded downsample of peak amplitude over the recording. Relative logarithmic
    // display only; not a calibrated sound level or a clinical classification.
    static func overview(_ url: URL, columns: Int = 240) -> [Float] {
        guard columns > 0, let file = try? AVAudioFile(forReading: url), file.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8192) else { return [] }
        var peaks = Array(repeating: Float(0), count: columns)
        let total = Double(file.length)
        do {
            while file.framePosition < file.length {
                let offset = file.framePosition
                try file.read(into: buffer)
                guard buffer.frameLength > 0, let channel = buffer.floatChannelData?[0] else { break }
                var frame = 0
                while frame < Int(buffer.frameLength) {
                    let index = offset + Int64(frame)
                    let bin = min(columns - 1, Int(Double(index) / total * Double(columns)))
                    let boundary = Int64(ceil(Double(bin + 1) * total / Double(columns)))
                    let count = min(Int(buffer.frameLength) - frame, max(1, Int(boundary - index)))
                    var peak: Float = 0
                    vDSP_maxmgv(channel.advanced(by: frame), 1, &peak, vDSP_Length(count))
                    peaks[bin] = max(peaks[bin], peak)
                    frame += count
                }
            }
        } catch { return [] }
        return peaks.map { max(0, min(1, (20 * log10(max(0.001, $0)) + 60) / 60)) }
    }

    // Keep suggestions at least 15 seconds apart so adjacent loud bins do not
    // all point to the same noise. Skip effectively silent segments.
    static func louderMoments(_ peaks: [Float], duration: TimeInterval) -> [TimeInterval] {
        guard !peaks.isEmpty, duration.isFinite, duration > 0 else { return [] }
        var selected = [TimeInterval]()
        for index in peaks.indices.sorted(by: { peaks[$0] > peaks[$1] }) {
            guard peaks[index] > 0.2 else { break }
            let time = (Double(index) + 0.5) / Double(peaks.count) * duration
            if selected.allSatisfy({ abs($0 - time) >= 15 }) {
                selected.append(time)
                if selected.count == 3 { break }
            }
        }
        return selected.sorted()
    }

    static func clip(_ url: URL, range: ClosedRange<TimeInterval>, start: Date, zone: String) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ResonanceAudioShare")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        // Delete old temporary clips on subsequent export; never touch a source segment.
        for old in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            if let modified = (try? old.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
               Date().timeIntervalSince(modified) > 24 * 3600 { try? FileManager.default.removeItem(at: old) }
        }
        let stamp = Stamp(wall: start, zone: zone)
        let output = folder.appending(path: NightAudioSegment(start: stamp).filename)
        let asset = AVURLAsset(url: url)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw CocoaError(.fileWriteUnknown)
        }
        exporter.outputURL = output
        exporter.outputFileType = .m4a
        exporter.timeRange = CMTimeRange(start: CMTime(seconds: range.lowerBound, preferredTimescale: 600),
                                         end: CMTime(seconds: range.upperBound, preferredTimescale: 600))
        await exporter.export()
        guard exporter.status == .completed else { throw exporter.error ?? CocoaError(.fileWriteUnknown) }
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                              ofItemAtPath: output.path)
        return output
    }
}
