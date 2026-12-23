import SwiftUI
import AVFoundation

// Audio stays in the same protected, excluded-from-backup night folder as the strap data.
// A manifest is written before each recording so previously completed segments survive a crash.
struct NightAudioSegment: Codable, Identifiable {
    let id: UUID
    var start: Stamp
    let filename: String
    var duration: TimeInterval?

    init(start: Stamp = Stamp(), id: UUID = UUID(), duration: TimeInterval? = nil) {
        self.id = id
        self.start = start
        self.duration = duration
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: start.zone) ?? TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss-Z"
        filename = "Sleep-audio-" + formatter.string(from: start.wall) + "-" + id.uuidString + ".m4a"
    }

    func offset(in night: Night) -> Double { max(0, start.seconds - night.start.seconds) }

    func clipRange(from position: TimeInterval, length: TimeInterval = 30, playableDuration: TimeInterval) -> ClosedRange<TimeInterval>? {
        guard position.isFinite, length.isFinite, playableDuration.isFinite, length > 0,
              playableDuration > 0, position >= 0, position < playableDuration else { return nil }
        return position...min(playableDuration, position + length)
    }
}

struct NightAudioFiles {
    let files: NightFiles
    let nightID: UUID
    static let chunkDuration: TimeInterval = 600
    static let maxDuration: TimeInterval = 12 * 3600
    static let maxBytes: Int64 = 1024 * 1024 * 1024
    static let reserveBytes: Int64 = 128 * 1024 * 1024

    var directory: URL { files.folder(nightID).appending(path: "audio") }
    func file(_ segment: NightAudioSegment) -> URL { directory.appending(path: segment.filename) }
    func manifest(_ segment: NightAudioSegment) -> URL { directory.appending(path: segment.id.uuidString + ".audioinfo") }

    func save(_ segment: NightAudioSegment) throws {
        try files.write(segment, to: manifest(segment))
    }

    func protect(_ segment: NightAudioSegment) throws {
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                              ofItemAtPath: file(segment).path)
        var url = file(segment)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    func list() -> [NightAudioSegment] {
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        return urls.filter { $0.pathExtension == "audioinfo" }.compactMap { url in
            guard var segment = try? files.read(NightAudioSegment.self, url),
                  FileManager.default.fileExists(atPath: file(segment).path) else { return nil }
            // Only a recoverable, playable incomplete segment is listed; never invent its duration.
            if segment.duration == nil {
                segment.duration = Self.playableDuration(file(segment))
            }
            guard let duration = segment.duration, duration.isFinite, duration > 0 else { return nil }
            return segment
        }.sorted { $0.start.seconds < $1.start.seconds }
    }

    static func playableDuration(_ url: URL) -> TimeInterval? {
        guard let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate > 0 else { return nil }
        let duration = Double(file.length) / file.processingFormat.sampleRate
        return duration.isFinite && duration > 0 ? duration : nil
    }

    var exists: Bool { FileManager.default.fileExists(atPath: directory.path) }

    func checkCapacity() throws {
        let fm = FileManager.default
        let attributes = try fm.attributesOfFileSystem(forPath: files.root.deletingLastPathComponent().path)
        guard let free = attributes[.systemFreeSize] as? NSNumber, free.int64Value > Self.reserveBytes else {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey]
        var bytes: Int64 = 0
        // Only enumerate audio folders, not the thousands of physiological chunks.
        for folder in try fm.contentsOfDirectory(at: files.root, includingPropertiesForKeys: nil)
            where UUID(uuidString: folder.lastPathComponent) != nil {
            let audio = folder.appending(path: "audio")
            guard fm.fileExists(atPath: audio.path) else { continue }
            for url in try fm.contentsOfDirectory(at: audio, includingPropertiesForKeys: Array(keys))
                where url.pathExtension == "m4a" {
                let values = try url.resourceValues(forKeys: keys)
                if values.isRegularFile == true { bytes += Int64(values.fileSize ?? 0) }
                if bytes >= Self.maxBytes { throw CocoaError(.fileWriteOutOfSpace) }
            }
        }
        // Reserve enough room for the next 10-minute chunk; never silently delete an old night.
        if bytes >= Self.maxBytes - 8 * 1024 * 1024 { throw CocoaError(.fileWriteOutOfSpace) }
    }
}

// Separate from Strap: microphone permission, failures and interruptions must not
// stop RR or motion recording. AVAudioRecorder + audio background mode supports
// recording with the screen locked once a user starts recording in the foreground.
final class NightMicrophone: NSObject, AVAudioRecorderDelegate {
    var status: (String, Bool) -> Void = { _, _ in }
    var event: (NightEvent) -> Void = { _ in }
    private var storage: NightAudioFiles?
    private var segment: NightAudioSegment?
    private var recorder: AVAudioRecorder?
    private var start: Stamp?
    private var enabled = false
    private var requestedID: UUID?
    private var sessionActive = false
    private var pausedByInterruption = false

    override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(interrupted(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        center.addObserver(self, selector: #selector(resetAudio(_:)), name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
    }

    deinit { NotificationCenter.default.removeObserver(self); stop() }

    func begin(files: NightFiles, night: Night) {
        guard !enabled else { return }
        enabled = true
        requestedID = night.id
        storage = NightAudioFiles(files: files, nightID: night.id)
        start = night.start
        status("Waiting for microphone permission…", true)
        AVAudioApplication.requestRecordPermission { [weak self] allowed in
            DispatchQueue.main.async {
                guard let self, self.enabled, self.requestedID == night.id else { return }
                guard allowed else {
                    self.fail("Microphone permission denied. Strap recording is still active.", kind: "audioPermissionDenied")
                    return
                }
                self.openSession()
            }
        }
    }

    private func openSession() {
        guard enabled else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            // No Bluetooth audio profile, noise cancellation or voice processing.
            // CoreBluetooth H10 recording is independent of this audio route.
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
            sessionActive = true
            if let builtIn = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
                try session.setPreferredInput(builtIn)
            }
            openSegment()
        } catch {
            fail("Microphone couldn’t start. Strap recording is still active.", kind: "audioError")
        }
    }

    private func openSegment() {
        guard enabled, let storage, let start else { return }
        let remaining = NightAudioFiles.maxDuration - max(0, Stamp().seconds - start.seconds)
        guard remaining > 0 else {
            fail("Microphone reached its 12-hour limit. Strap recording is still active.", kind: "audioLimit")
            return
        }
        var created: NightAudioSegment?
        do {
            try storage.checkCapacity()
            // Manifest first; AVAudioRecorder creates the actual protected local file.
            var item = NightAudioSegment()
            created = item
            try storage.save(item)
            let new = try AVAudioRecorder(url: storage.file(item), settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 32_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 48_000,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ])
            new.delegate = self
            guard new.prepareToRecord() else { throw CocoaError(.fileWriteUnknown) }
            try storage.protect(item)
            // Re-anchor just before record(), rather than including encoder setup.
            item.start = Stamp()
            segment = item
            recorder = new
            guard new.record(forDuration: min(remaining, NightAudioFiles.chunkDuration)) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try storage.save(item)
            status("Microphone recording · local audio", true)
            event(NightEvent(time: item.start, kind: "audioStart"))
        } catch {
            if let created, segment == nil {
                try? FileManager.default.removeItem(at: storage.file(created))
                try? FileManager.default.removeItem(at: storage.manifest(created))
            }
            fail("Microphone stopped. Check available storage or microphone access. Strap recording is still active.", kind: "audioError")
        }
    }

    private func closeSegment() {
        guard let current = recorder, var item = segment, let storage else { return }
        recorder = nil
        segment = nil
        current.delegate = nil
        current.stop()
        // Reading the finalized file gives the encoded duration, not wall-clock elapsed time.
        if let seconds = NightAudioFiles.playableDuration(storage.file(item)) {
            item.duration = seconds
            do { try storage.save(item) } catch { /* Initial manifest still allows recovery. */ }
        }
        // Keep an undecodable partial file rather than discarding potentially recoverable audio.

        event(NightEvent(kind: "audioEnd"))
    }

    func stop() {
        enabled = false
        requestedID = nil
        closeSegment()
        storage = nil
        start = nil
        pausedByInterruption = false
        if sessionActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            sessionActive = false
        }
    }

    func stopOnly() {
        stop()
        status("Microphone off. Strap recording is still active.", false)
    }

    private func fail(_ message: String, kind: String) {
        stop()
        status(message, false)
        event(NightEvent(kind: kind))
    }

    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        guard self.recorder === recorder else { return }
        closeSegment()
        if flag && enabled && !pausedByInterruption { openSegment() }
        else if enabled { fail("Microphone interrupted. Strap recording is still active.", kind: "audioError") }
    }

    func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        guard self.recorder === recorder else { return }
        fail("Microphone encoding failed. Strap recording is still active.", kind: "audioError")
    }

    @objc private func interrupted(_ note: Notification) {
        if !Thread.isMainThread { DispatchQueue.main.async { [weak self] in self?.interrupted(note) }; return }
        guard enabled,
              let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began {
            pausedByInterruption = true
            closeSegment()
            status("Microphone interrupted · waiting to resume", true)
            event(NightEvent(kind: "audioInterrupted"))
        } else if pausedByInterruption {
            pausedByInterruption = false
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            if options.contains(.shouldResume) { openSession() }
            else { fail("Microphone interruption ended without resuming. Strap recording is still active.", kind: "audioError") }
        }
    }

    @objc private func resetAudio(_ note: Notification) {
        if !Thread.isMainThread { DispatchQueue.main.async { [weak self] in self?.resetAudio(note) }; return }
        guard enabled else { return }
        fail("System audio restarted. Microphone stopped; strap recording is still active.", kind: "audioError")
    }
}

#if DEBUG && targetEnvironment(simulator)
// Test-only synthetic audio. Never requests or uses the simulator's microphone.
extension NightAudioFiles {
    static func seedUITest(_ files: NightFiles) throws {
        let night = Night(end: Stamp(), interrupted: false)
        try files.write(night, to: files.folder(night.id).appending(path: "night"))
        let audio = NightAudioFiles(files: files, nightID: night.id)
        var item = NightAudioSegment(start: night.start)
        try audio.save(item)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC,
                                        AVSampleRateKey: 32_000,
                                        AVNumberOfChannelsKey: 1,
                                        AVEncoderBitRateKey: 48_000]
        do {
            let writer = try AVAudioFile(forWriting: audio.file(item), settings: settings)
            guard let sample = AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: 96_000),
                  let channel = sample.floatChannelData?[0] else { throw CocoaError(.fileWriteUnknown) }
            sample.frameLength = sample.frameCapacity
            for i in 0..<Int(sample.frameLength) { channel[i] = 0.02 * sin(Float(i) * 0.08) }
            try writer.write(from: sample)
        }
        try audio.protect(item)
        item.duration = 3
        try audio.save(item)
    }
}
#endif
