import SwiftUI
import CoreBluetooth
import Darwin
import CryptoKit
import simd

struct Stamp: Codable {
    var wall = Date()
    var seconds = Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
    var zone = TimeZone.current.identifier
}

struct NightEvent: Codable {
    var time = Stamp()
    var kind: String
    var ticks: [Int]?
    var contact: Bool?
    var lastSampleNS: UInt64?
    var xyzMG: [Int16]?
}

struct Night: Codable, Identifiable {
    var id = UUID()
    var start = Stamp()
    var end: Stamp?
    var nap = false
    var interrupted = true
    var duration: Double { max(0, (end?.seconds ?? start.seconds) - start.seconds) }
}

struct SavedOrientation: Codable {
    let axes: [[Int16]]
    var strapKey: Data?

    init?(events: [NightEvent]) {
        var saved = [[Int16]]()
        for event in events {
            if event.kind == "resetOrientation" { saved.removeAll() }
            if event.kind == "axis", let vector = event.xyzMG { saved.append(vector) }
        }
        axes = saved
        guard orientation != nil else { return nil }
    }

    var orientation: Orientation? {
        guard axes.count == 3 else { return nil }
        var result = Orientation()
        for axis in axes {
            guard axis.count == 3 else { return nil }
            let vector = Gravity(Double(axis[0]), Double(axis[1]), Double(axis[2]))
            guard (995...1005).contains(simd_length(vector)), result.add(simd_normalize(vector)) else { return nil }
        }
        return result
    }

    static func key(_ id: UUID) -> Data {
        Data(SHA256.hash(data: Data(id.uuidString.utf8)))
    }

    func matches(_ key: Data, upright: Gravity) -> Bool {
        guard strapKey == nil || strapKey == key, let orientation else { return false }
        return simd_dot(orientation.axes[0], upright) >= 0.97
    }
}

struct NightFiles {
    var root = URL.applicationSupportDirectory.appending(path: "Overnight")
    var calibrationURL: URL { root.appending(path: "saved-orientation") }
    var reserveBytes: Int64 = 32 * 1024 * 1024
    private let fm = FileManager.default

    func folder(_ id: UUID) -> URL { root.appending(path: id.uuidString) }

    func write<T: Encodable>(_ value: T, to url: URL) throws {
        var dir = url.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                               attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try dir.setResourceValues(flags)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(value).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func checkSpace() throws {
        let attrs = try fm.attributesOfFileSystem(forPath: root.deletingLastPathComponent().path)
        guard let bytes = attrs[.systemFreeSize] as? NSNumber, bytes.int64Value > reserveBytes
        else { throw CocoaError(.fileWriteOutOfSpace) }
    }

    func read<T: Decodable>(_ type: T.Type, _ url: URL) throws -> T {
        try PropertyListDecoder().decode(type, from: Data(contentsOf: url))
    }

    func chunks(_ id: UUID) throws -> [URL] {
        try fm.contentsOfDirectory(at: folder(id), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "chunk" }.sorted { $0.path < $1.path }
    }

    func events(_ id: UUID) throws -> [NightEvent] {
        try chunks(id).flatMap { try read([NightEvent].self, $0) }
    }

    func list() throws -> [Night] {
        guard fm.fileExists(atPath: root.path) else { return [] }
        let dirs = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        return try dirs.compactMap { dir -> Night? in
            guard UUID(uuidString: dir.lastPathComponent) != nil else { return nil }
            let file = dir.appending(path: "night")
            guard fm.fileExists(atPath: file.path) else { return nil }
            var night = try read(Night.self, file)
            if night.end == nil, let last = try chunks(night.id).last {
                night.end = try read([NightEvent].self, last).last?.time
            }
            return night
        }.sorted { $0.start.wall > $1.start.wall }
    }
}

// Polar PMD ACC, 25 Hz, 16 bit, ±2 g. Only accept the requested raw type 1.
final class MotionChannel {
    static let service = CBUUID(string: "FB005C80-02E7-F387-1CAD-8ACD2D8DF0C8")
    static let control = CBUUID(string: "FB005C81-02E7-F387-1CAD-8ACD2D8DF0C8")
    static let data = CBUUID(string: "FB005C82-02E7-F387-1CAD-8ACD2D8DF0C8")
    var status: (String) -> Void = { _ in }
    var receive: (NightEvent) -> Void = { _ in }
    private var point: CBCharacteristic?
    private var streaming = false
    private var requested = false

    func discover(_ device: CBPeripheral, service: CBService) {
        guard let control = service.characteristics?.first(where: { $0.uuid == Self.control }),
              let data = service.characteristics?.first(where: { $0.uuid == Self.data })
        else { status("Motion unavailable"); return }
        point = control
        device.setNotifyValue(true, for: control)
        device.setNotifyValue(true, for: data)
    }

    func subscribed(_ device: CBPeripheral, _ c: CBCharacteristic) {
        guard c.isNotifying else { status("Motion subscription failed"); return }
        guard !requested, let point, point.isNotifying,
              point.service?.characteristics?.contains(where: { $0.uuid == Self.data && $0.isNotifying }) == true else { return }
        requested = true
        device.writeValue(Data([2,2, 0,1,25,0, 1,1,16,0, 2,1,2,0]), for: point, type: .withResponse)
    }

    func reset(_ device: CBPeripheral? = nil) {
        if let device, let point, streaming, device.state == .connected {
            device.writeValue(Data([3,2]), for: point, type: .withResponse)
        }
        point = nil
        streaming = false
        requested = false
    }

    func update(_ c: CBCharacteristic) {
        guard let bytes = c.value else { return }
        if c.uuid == Self.control {
            guard bytes.starts(with: [0xf0,2,2]), bytes.count >= 4 else { return }
            streaming = bytes[3] == 0
            status(streaming ? "Waiting for motion" : "25 Hz motion unavailable")
        } else if streaming && c.uuid == Self.data {
            guard let event = Self.decode(Array(bytes)) else {
                status("Unsupported motion frame")
                receive(NightEvent(kind: "motionGap"))
                return
            }
            receive(event)
        }
    }

    static func decode(_ bytes: [UInt8]) -> NightEvent? {
        guard bytes.count >= 16, bytes[0] == 2, bytes[9] == 1, (bytes.count - 10) % 6 == 0 else { return nil }
        let ns = bytes[1...8].reversed().reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        let xyz = stride(from: 10, to: bytes.count, by: 2).map {
            Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8)
        }
        return NightEvent(kind: "motion", lastSampleNS: ns, xyzMG: xyz)
    }
}

// Calibration needs a recent set of real vectors, not a perfectly periodic BLE clock.
// Timing tolerance here never changes saved timestamps or recording coverage.
struct CalibrationBuffer {
    private(set) var vectors = [Gravity]()
    private(set) var lastArrival: Double?
    private(set) var lastReset = "start"
    private var lastSource: UInt64?

    mutating func reset(_ reason: String) {
        vectors.removeAll(keepingCapacity: true)
        lastArrival = nil
        lastSource = nil
        lastReset = reason
    }

    mutating func append(_ event: NightEvent) -> Int {
        let batch = event.vectors
        guard let source = event.lastSampleNS, !batch.isEmpty else {
            reset("invalidFrame")
            return 0
        }
        if let lastArrival, event.time.seconds - lastArrival >= 3 { reset("arrivalGap") }
        if let lastSource {
            if source == lastSource { return 0 }
            let elapsed = (Double(source) - Double(lastSource)) / 1e9
            let expected = Double(batch.count) / 25
            if elapsed < 0 || abs(elapsed - expected) > 0.25 { reset("sourceGap") }
        }
        lastSource = source
        lastArrival = event.time.seconds
        vectors = Array((vectors + batch).suffix(125))
        return batch.count
    }
}

final class NightRecorder: ObservableObject {
    let files: NightFiles
    private let strap = Strap()
    private let core = Core()
    private let microphone = NightMicrophone()
    @Published private(set) var audioStatus = ""
    @Published private(set) var microphoneEnabled = false
    @Published var nights = [Night]()
    @Published var active: Night?
    @Published var error = ""
    @Published var rr = ""
    @Published var motion = ""
    private var pending = [NightEvent]()
    private var index = 0
    private var lastSave = 0.0
    @Published var intervals = StreamCheck()
    @Published var samples = StreamCheck()
    @Published var emptyPackets = 0
    @Published var now = 0.0
    private var waitingSince: Double?
    #if DEBUG
    @Published var usb = false {
        didSet {
            if usb { updateUSB() }
            else { try? FileManager.default.removeItem(at: USBCheck.url) }
        }
    }
    private func updateUSB() {
        guard usb else { return }
        let now = Stamp().seconds
        let snapshot = USBCheck(updated: Date(), rrActive: intervals.current(now),
                                motionActive: samples.current(now), chunksWritten: index > 0,
                                rrPause: intervals.pauses > 0, motionPause: samples.pauses > 0,
                                savedSteps: orientation.axes.count, readiness: readiness(at: now),
                                stable: stable(at: now), lastRejection: rejection,
                                rejectedAttempts: rejectedAttempts, collected: buffer.vectors.count,
                                bufferReset: buffer.lastReset)
        do { try snapshot.write() }
        catch { if UIApplication.shared.isProtectedDataAvailable { self.error = "USB check unavailable." } }
    }
    #endif
    @Published private(set) var buffer = CalibrationBuffer()
    private var lastMotion: Double? { buffer.lastArrival }
    @Published var orientation = Orientation()
    private var recent: [Gravity] { buffer.vectors }

    @Published private(set) var rejection: CaptureState?
    private var rejectedAttempts = 0

    @Published private(set) var savedOrientation: SavedOrientation?
    @Published private(set) var reuseStatus = ""
    private var connectedKey: Data?
    @Published private(set) var checkingFit = false

    func saveOrientation(_ saved: SavedOrientation) throws {
        try files.write(saved, to: files.calibrationURL)
        savedOrientation = saved
    }

    func forgetOrientation() {
        do {
            try FileManager.default.removeItem(at: files.calibrationURL)
            savedOrientation = nil
        } catch { self.error = "Couldn’t remove the saved calibration." }
    }

    private func checkFit() {
        guard checkingFit, var saved = savedOrientation, let key = connectedKey,
              let upright = Orientation.stable(recent) else { return }
        guard saved.strapKey == nil || saved.strapKey == key else {
            checkingFit = false
            reuseStatus = "Different H10. Calibrate this strap below."
            return
        }
        guard saved.matches(key, upright: upright), let restored = saved.orientation else {
            reuseStatus = "Upright angle differs. Sit upright, check strap placement or calibrate again."
            return
        }
        checkingFit = false
        if saved.strapKey == nil {
            saved.strapKey = key
            do { try saveOrientation(saved) }
            catch { self.error = "Couldn’t link calibration to this strap. Calibrate below."; return }
        }
        orientation = restored
        rejection = nil
        reuseStatus = "Saved calibration applied. Check the estimate after turning."
        let time = Stamp()
        record(NightEvent(time: time, kind: "reusedOrientation"))
        for (index, axis) in saved.axes.enumerated() {
            record(NightEvent(time: time, kind: "axis", xyzMG: axis), flush: index == 2)
        }
    }

    func readiness(at time: Double) -> CaptureState {
        orientation.readiness(recent, age: time - (lastMotion ?? -.infinity))
    }

    func stable(at time: Double) -> Bool {
        guard let lastMotion, time - lastMotion < 3 else { return false }
        return Orientation.stable(recent) != nil
    }

    func livePose(at time: Double) -> Pose {
        guard let lastMotion, time - lastMotion < 3 else { return .unknown }
        return orientation.classify(recent)
    }

    func calibrate() {
        guard active != nil, orientation.next != nil else { return }
        let state = readiness(at: Stamp().seconds)
        guard state == .ready, let axis = Orientation.stable(recent), orientation.add(axis) else {
            rejection = state
            rejectedAttempts += 1
            #if DEBUG
            updateUSB()
            #endif
            return
        }
        checkingFit = false
        reuseStatus = ""
        rejection = nil
        if orientation.next != nil { buffer.reset("nextPose") }
        record(NightEvent(kind: "axis", xyzMG: [axis.x, axis.y, axis.z].map { Int16(($0 * 1000).rounded()) }), flush: true)
        #if DEBUG
        updateUSB()
        #endif
    }

    func resetOrientation() {
        checkingFit = false
        reuseStatus = ""
        orientation = Orientation()
        rejection = nil
        rejectedAttempts = 0
        buffer.reset("start")
        if active != nil {
            record(NightEvent(kind: "resetOrientation"), flush: true)
            #if DEBUG
            updateUSB()
            #endif
        }
    }

    private var timer: Timer?

    init() {
        #if DEBUG && targetEnvironment(simulator)
        if let run = ProcessInfo.processInfo.environment["OVERNIGHT_UI_TEST"], let id = UUID(uuidString: run) {
            files = NightFiles(root: URL.temporaryDirectory.appending(path: id.uuidString))
        } else { files = NightFiles() }
        #else
        files = NightFiles()
        #endif
        if FileManager.default.fileExists(atPath: files.calibrationURL.path) {
            do {
                let saved = try files.read(SavedOrientation.self, files.calibrationURL)
                guard saved.orientation != nil else { throw CocoaError(.fileReadCorruptFile) }
                savedOrientation = saved
            } catch { self.error = "Couldn’t load saved calibration. Calibrate again." }
        }
        microphone.status = { [weak self] message, enabled in
            self?.audioStatus = message
            self?.microphoneEnabled = enabled
        }
        microphone.event = { [weak self] in self?.record($0, flush: true) }
        strap.motion = MotionChannel()
        strap.status = { [weak self] in self?.rr = $0 }
        strap.signalLost = { [weak self] in
            self?.waitingSince = nil
            self?.buffer.reset("disconnect")
            self?.motion = "Motion interrupted"
            self?.record(NightEvent(kind: "disconnect"), flush: true)
        }
        strap.motion?.status = { [weak self] message in
            self?.motion = message
        }
        strap.modelDetected = { [weak self] isH10, id in
            self?.connectedKey = isH10 ? SavedOrientation.key(id) : nil
            if !isH10 { self?.checkingFit = false; self?.reuseStatus = "H9 has no motion stream." }
            self?.record(NightEvent(kind: isH10 ? "H10" : "H9"))
        }
        strap.motion?.receive = { [weak self] event in
            guard let self else { return }
            let count = buffer.append(event)
            if count > 0 {
                samples.receive(count, at: event.time.seconds)
                motion = "Receiving motion · 25 Hz requested"
            }
            self.record(event)
            if active != nil && count > 0 { checkFit() }
        }
        strap.receive = { [weak self] data in
            guard let self else { return }
            let time = Stamp()
            let row = core.call("parseHR", [Array(data)])?.toDictionary() as? Row
            let ticks = (row?["rr"] as? [NSNumber])?.map(\.intValue)
            let contact = row?["contact"] as? Bool
            let count = ticks?.filter { $0 > 0 }.count ?? 0
            if contact == false {
                rr = "Check contact"
                waitingSince = nil
            } else if row == nil {
                rr = "Unreadable RR packet"
            } else if count > 0 {
                intervals.receive(count, at: time.seconds)
                waitingSince = time.seconds
                rr = "Receiving RR"
            } else {
                emptyPackets += 1
                if waitingSince == nil { waitingSince = time.seconds }
                if !intervals.current(time.seconds) { rr = intervals.last == nil ? "Waiting for RR" : "RR interrupted" }
            }
            record(NightEvent(time: time, kind: row == nil ? "invalidRR" : "rr", ticks: ticks, contact: contact))
        }
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["OVERNIGHT_UI_TEST"] != nil &&
            ProcessInfo.processInfo.environment["OVERNIGHT_AUDIO_UI_TEST"] == "1" {
            try? NightAudioFiles.seedUITest(files)
        }
        #endif
        reload()
    }

    func reload() {
        do { nights = try files.list() }
        catch { self.error = "Couldn’t read all recordings." }
    }

    func start(nap: Bool, audio: Bool = false) {
        guard active == nil else { return }
        error = ""
        let night = Night(nap: nap)
        do {
            try files.write(night, to: files.folder(night.id).appending(path: "night"))
            try files.checkSpace()
        } catch {
            try? FileManager.default.removeItem(at: files.folder(night.id))
            self.error = "Can’t start. Check available storage."
            return
        }
        resetOrientation()
        connectedKey = nil
        checkingFit = savedOrientation != nil
        if checkingFit { reuseStatus = "Stay upright until you see Saved calibration applied. Collection starts when motion arrives." }
        active = night
        index = 0
        lastSave = night.start.seconds
        intervals = StreamCheck()
        samples = StreamCheck()
        now = night.start.seconds
        emptyPackets = 0
        waitingSince = nil
        rr = "Waiting for strap"
        motion = "Waiting for H10"
        strap.connect()
        microphoneEnabled = audio
        audioStatus = audio ? "Preparing microphone…" : "Microphone off"
        if audio { microphone.begin(files: files, night: night) }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = Stamp()
            self.now = now.seconds
            if let waitingSince, now.seconds - waitingSince > 5 { rr = "RR interrupted" }
            #if DEBUG
            updateUSB()
            #endif
            if let lastMotion, now.seconds - lastMotion > 5 { motion = "Motion interrupted"; buffer.reset("arrivalGap") }
            if now.seconds - lastSave >= 10 { record(NightEvent(time: now, kind: "anchor")) }
        }
    }

    func record(_ event: NightEvent, flush: Bool = false) {
        guard let active else { return }
        pending.append(event)
        guard flush || event.time.seconds - lastSave >= 10 else { return }
        do {
            try files.checkSpace()
            try files.write(pending, to: files.folder(active.id).appending(path: String(format: "%08d.chunk", index)))
            pending.removeAll(keepingCapacity: true)
            lastSave = event.time.seconds
            index += 1
        } catch {
            finish()
            self.error = "Storage interrupted recording. Only saved chunks were recovered."
        }
    }

    func stopMicrophone() {
        microphone.stopOnly()
        microphoneEnabled = false
    }

    func stop() {
        microphone.stop()
        let end = Stamp()
        record(NightEvent(time: end, kind: "stop"), flush: true)
        guard var night = active else { return }
        night.end = end
        night.interrupted = false
        do { try files.write(night, to: files.folder(night.id).appending(path: "night")) }
        catch { self.error = "Recording recovered as partial." }
        finish()
    }

    private func finish() {
        #if DEBUG
        usb = false
        #endif
        active = nil
        microphone.stop()
        microphoneEnabled = false
        timer?.invalidate()
        strap.close()
        pending.removeAll()
        reload()
    }

    func delete(_ night: Night) {
        do { try FileManager.default.removeItem(at: files.folder(night.id)); reload() }
        catch { self.error = "Couldn’t delete recording." }
    }
}

struct StreamCheck {
    var count = 0
    var last: Double?
    var pauses = 0

    mutating func receive(_ n: Int, at time: Double) {
        guard n > 0 else { return }
        if let last, time - last > 5 { pauses += 1 }
        last = time
        count += n
    }

    func current(_ now: Double) -> Bool {
        guard let last else { return false }
        return now - last <= 5
    }

    func summary(_ now: Double) -> String {
        let age = last.map { "\(max(0, Int(now - $0))) s ago" } ?? "Waiting"
        return "\(count) · \(age) · \(pauses) pauses over 5 s"
    }
}

#if DEBUG
struct USBCheck: Codable {
    static var url: URL { URL.cachesDirectory.appending(path: "resonance-check.json") }
    let updated: Date
    let rrActive: Bool
    let motionActive: Bool
    let chunksWritten: Bool
    let rrPause: Bool
    let motionPause: Bool
    let savedSteps: Int
    let readiness: CaptureState
    let stable: Bool
    let lastRejection: CaptureState?
    let rejectedAttempts: Int
    let collected: Int
    let bufferReset: String

    func write() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try encoder.encode(self).write(to: Self.url, options: [.atomic, .completeFileProtection])
    }
}
#endif
