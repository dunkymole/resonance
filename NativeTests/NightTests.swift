import XCTest
@testable import Resonance

final class NightTests: XCTestCase {
    func testSummaryExcludesPartialAndRejectedWindows() {
        let windows = [RRWindow(id: 0, bpm: 60, rmssdMS: 20),
                       RRWindow(id: 1, excluded: true, bpm: 95, rmssdMS: 80),
                       RRWindow(id: 2, bpm: 50, rmssdMS: 30),
                       RRWindow(id: 3, bpm: 90, rmssdMS: 45)]
        let summary = NightSummary(windows: windows, duration: 980)
        XCTAssertEqual(summary.full, 3)
        XCTAssertEqual(summary.usable, 2)
        XCTAssertEqual(summary.bpm, 55)
        XCTAssertEqual(summary.rmssd, 25)
        XCTAssertNil(NightSummary(windows: windows, duration: 40).bpm)
    }

    func testPositionSummarySeparatesMotionAndFit() {
        var track = MotionTrack(night: Night(), events: [])
        XCTAssertTrue(track.positionSummary.contains("No motion"))
        track.covered = 120
        XCTAssertTrue(track.positionSummary.contains("no complete fit"))
        track.poses = Array(repeating: .left, count: 24)
        track.reusedAtSeconds = 60
        XCTAssertTrue(track.positionSummary.contains("1 min provisional"))
        XCTAssertTrue(track.positionSummary.contains("after fit · 1 min"))
    }

    func testMotion() throws {
        let frame: [UInt8] = [2,1,2,0,0,0,0,0,0,1,255,255,0,0,232,3]
        let sample = try XCTUnwrap(MotionChannel.decode(frame))
        XCTAssertEqual(sample.lastSampleNS, 513)
        XCTAssertEqual(sample.xyzMG, [-1,0,1000])
        XCTAssertNil(MotionChannel.decode(Array(frame.dropLast())))
    }

    func testInterruptedRecoveryAcrossClockChange() throws {
        let files = NightFiles(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: files.root) }
        let night = Night()
        let dir = files.folder(night.id)
        try files.write(night, to: dir.appending(path: "night"))
        let end = Stamp(wall: night.start.wall.addingTimeInterval(-3600), seconds: night.start.seconds + 42)
        let events = [NightEvent(time: night.start, kind: "rr", ticks: [1024]),
                      NightEvent(time: end, kind: "disconnect")]
        try files.write(events, to: dir.appending(path: "00000000.chunk"))
        let recovered = try XCTUnwrap(files.list().first)
        XCTAssertTrue(recovered.interrupted)
        XCTAssertEqual(recovered.duration, 42, accuracy: 0.001)
        XCTAssertEqual(try files.events(night.id).map(\.kind), ["rr","disconnect"])
    }
}

extension NightTests {
    func testRotatedOrientationAndAbstention() {
        let axes = [Gravity(0,1,0), Gravity(-1,0,0), Gravity(0,0,-1)]
        let orientation = Orientation(axes: axes)
        for (pose, axis) in zip(Pose.allCases, axes + [-axes[2], -axes[1]]) {
            let samples = Array(repeating: axis * 1000 + Gravity(35,0,0), count: 125)
            XCTAssertEqual(orientation.classify(samples), pose)
            XCTAssertEqual(orientation.classify(Array(samples.dropLast())), .unknown)
        }
        for vector in [Gravity(700,700,0), Gravity(100,200,0)] {
            XCTAssertEqual(orientation.classify(Array(repeating: vector, count: 125)), .unknown)
        }
        var transition = Array(repeating: axes[0] * 1000, count: 125)
        transition[60] = axes[1] * 1000
        XCTAssertEqual(orientation.classify(transition), .unknown)
    }

    func testMotionGapAndDuration() {
        var night = Night(start: Stamp(seconds: 1000.125))
        func stamp(_ t: Double) -> Stamp { Stamp(seconds: night.start.seconds + t) }
        night.end = stamp(16.5)
        var events = [[1000,0,0],[0,1000,0],[0,0,1000]].map {
            NightEvent(time: stamp(0), kind: "axis", xyzMG: $0.map { Int16($0) })
        }
        for second in [5,5,15] {
            events.append(NightEvent(time: stamp(Double(second)), kind: "motion",
                                     lastSampleNS: UInt64(second) * 1_000_000_000,
                                     xyzMG: Array(repeating: [0,1000,0], count: 125).flatMap { $0 }))
        }
        let track = MotionTrack(night: night, events: events)
        XCTAssertEqual(track.poses, [.back,.unknown,.back,.unknown])
        XCTAssertEqual(track.seconds(.unknown), 6.5)
        XCTAssertEqual(track.longestGap, 5, accuracy: 0.001)
        XCTAssertEqual(track.covered, 10, accuracy: 0.001)
    }
}

extension NightTests {
    func testTravelMidnightNapAndInterruptedLink() throws {
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-29T00:10:00Z"))
        let evening = Entry(time: Stamp(wall: date.addingTimeInterval(-5400), zone: "Europe/Zurich"), morning: false)
        let night = Night(start: Stamp(wall: date), end: Stamp(wall: date.addingTimeInterval(21600)))
        let nap = Night(start: evening.time, end: evening.time, nap: true)
        let linked = Entry.linked([evening], nights: [nap,night])
        XCTAssertEqual(linked.first?.nightID, night.id)
        XCTAssertEqual(Entry.preceding(date.addingTimeInterval(22000), nights: [nap,night]), night.id)
        XCTAssertNil(Entry.preceding(date, nights: [nap]))
        XCTAssertEqual(evening.time.day, "2026-03-28")
        XCTAssertEqual(Stamp(wall: date, zone: "America/New_York").day, "2026-03-28")
        XCTAssertNil(evening.ratings["Stress"])
        XCTAssertTrue(night.interrupted)
    }

    @MainActor func testWeekAcrossDST() {
        let stamp = Stamp(wall: Date(timeIntervalSince1970: 1774936800), zone: "Europe/Zurich")
        let days = WeekReview.days(ending: stamp, offset: 0)
        XCTAssertEqual(Set(days).count, 7)
        XCTAssertTrue(days.contains("2026-03-29"))
    }
}

extension NightTests {
    func testQualityWindowsAndPartialOverlap() throws {
        var night = Night(start: Stamp(seconds: 1000.125))
        let origin = night.start.seconds
        night.end = Stamp(seconds: origin + 650)
        var events = (1...650).map { second in
            NightEvent(time: Stamp(wall: Date(timeIntervalSince1970: Double(second) * 1.01),
                                   seconds: origin + Double(second)), kind: "rr", ticks: [1024])
        }
        events[400].ticks = [12]
        events.insert(events[450], at: 451)
        let report = NightExport(night: night, events: events)
        XCTAssertEqual(report.rr.windows.count, 3)
        XCTAssertEqual(report.rr.windows[0].bpm, 60)
        XCTAssertEqual(report.rr.windows[0].rmssdMS, 0)
        XCTAssertNil(report.rr.windows[1].bpm)
        XCTAssertNil(report.rr.windows[2].rmssdMS)
        XCTAssertGreaterThanOrEqual(report.rr.rejected, 2)
        XCTAssertLessThanOrEqual(report.rr.covered, 650)
        XCTAssertEqual(report.motion.seconds(.unknown), 650)
        XCTAssertFalse(try LocalJSON(report).data.isEmpty)
        events.removeSubrange(80...130)
        let missing = NightExport(night: night, events: events)
        XCTAssertNil(missing.rr.windows.first?.bpm)
        XCTAssertGreaterThanOrEqual(missing.rr.longestGap, 51)
    }
}

extension NightTests {
    func testEightHoursSyntheticWithMotionClockDriftAndContactLoss() {
        // Exact synthetic boundaries must not depend on the simulator's fractional uptime.
        var night = Night(start: Stamp(seconds: 1000))
        let origin = night.start.seconds
        night.end = Stamp(seconds: origin + 28800)
        let batch: [Int16] = Array(repeating: [0,0,1000], count: 25).flatMap { $0 }
        var events = [NightEvent]()
        for second in 1...28800 {
            let time = Stamp(seconds: origin + Double(second))
            events.append(NightEvent(time: time, kind: "rr", ticks: [1024], contact: second != 99))
            if !(500...509).contains(second) {
                events.append(NightEvent(time: time, kind: "motion",
                                         lastSampleNS: UInt64(second) * 1_000_050_000, xyzMG: batch))
            }
        }
        let report = NightExport(night: night, events: events)
        XCTAssertEqual(report.rr.windows.count, 96)
        XCTAssertNil(report.rr.windows.first?.bpm)
        XCTAssertEqual(report.rr.windows.last?.bpm, 60)
        XCTAssertEqual(report.motion.longestGap, 10, accuracy: 0.1)
        XCTAssertLessThanOrEqual(report.motion.covered, 28791)
        XCTAssertGreaterThan(report.motion.covered, 28785)
    }
}

extension NightTests {
    func testComparisonsExcludeUnstableAndRejectedWindows() {
        let windows = [
            RRWindow(id: 0, bpm: 61, rmssdMS: 31, stablePose: .left),
            RRWindow(id: 1, bpm: 60, rmssdMS: 32, stablePose: .left),
            RRWindow(id: 2, excluded: true, bpm: 90, rmssdMS: 70, stablePose: .left),
            RRWindow(id: 3, bpm: 65, rmssdMS: 25)
        ]
        XCTAssertFalse(PoseComparison.hardwareValidated)
        let groups = PoseComparison.groups(windows)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.minutes, 10)
        XCTAssertEqual(groups.first?.bpm, 60...61)
        XCTAssertEqual(groups.first?.rmssd, 31...32)
    }
}

extension NightTests {
    func testStorageReserveRefusesFurtherChunks() {
        let files = NightFiles(root: URL.temporaryDirectory.appending(path: UUID().uuidString),
                               reserveBytes: .max)
        XCTAssertThrowsError(try files.checkSpace()) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileWriteOutOfSpace)
        }
    }
}

extension NightTests {
    func testEmptyNotificationsBetweenBeatsAndRealDropout() {
        let start = Stamp(seconds: 1000.125)
        let night = Night(start: start, end: Stamp(seconds: start.seconds + 300))
        var events = [NightEvent]()
        for i in 1...300 {
            let t = start.seconds + Double(i)
            events.append(NightEvent(time: Stamp(seconds: t - 0.5), kind: "rr", ticks: []))
            events.append(NightEvent(time: Stamp(seconds: t), kind: "rr", ticks: [1024]))
        }
        XCTAssertEqual(NightExport(night: night, events: events).rr.windows.first?.bpm, 60)
        events[99].ticks = []
        XCTAssertNil(NightExport(night: night, events: events).rr.windows.first?.bpm)
        var stream = StreamCheck()
        stream.receive(2, at: 1)
        stream.receive(0, at: 4)
        XCTAssertTrue(stream.current(5))
        XCTAssertFalse(stream.current(7))
        stream.receive(1, at: 8)
        XCTAssertEqual(stream.pauses, 1)
        XCTAssertEqual(stream.count, 3)
    }
}

extension NightTests {
    func testCalibrationFeedbackAndCompletion() {
        var orientation = Orientation()
        let upright = Gravity(0, 1000, 0)
        let back = Gravity(0, 0, 1000)
        let left = Gravity(1000, 0, 0)
        func window(_ v: Gravity) -> [Gravity] { Array(repeating: v, count: 125) }
        XCTAssertEqual(orientation.readiness(window(upright), age: 3), .noMotion)
        XCTAssertEqual(orientation.readiness([upright], age: 0), .collecting)
        var moving = window(upright)
        moving[50] = left
        XCTAssertEqual(orientation.readiness(moving, age: 0), .moving)
        for vector in [upright, back] {
            XCTAssertEqual(orientation.readiness(window(vector), age: 1), .ready)
            XCTAssertTrue(orientation.add(vector / 1000))
        }
        XCTAssertEqual(orientation.next, .left)
        XCTAssertEqual(orientation.readiness(window(back), age: 1), .overlap)
        XCTAssertEqual(orientation.saved, "Upright · Back")
        XCTAssertEqual(orientation.readiness(window(left), age: 1), .ready)
        XCTAssertTrue(orientation.add(left / 1000))
        XCTAssertNil(orientation.next)
        XCTAssertEqual(orientation.readiness([], age: 8), .complete)
        XCTAssertEqual(orientation.classify(window(-left)), .right)
        XCTAssertEqual(orientation.classify(window(-back)), .front)
    }

    func testRecordingRetainsEarlierPosesAfterReset() {
        let start = Stamp(seconds: 1000.125)
        let night = Night(start: start, end: Stamp(seconds: start.seconds + 10))
        let axes = [[1000,0,0], [0,1000,0], [0,0,1000]].map {
            NightEvent(kind: "axis", xyzMG: $0.map { Int16($0) })
        }
        func batch(_ second: Int) -> NightEvent {
            NightEvent(time: Stamp(seconds: start.seconds + Double(second)), kind: "motion",
                       lastSampleNS: UInt64(second) * 1_000_000_000,
                       xyzMG: Array(repeating: [0,0,1000], count: 125).flatMap { $0 })
        }
        let before = axes + [batch(5)]
        XCTAssertEqual(MotionTrack(night: night, events: before).savedSteps, 3)
        let after = before + [NightEvent(kind: "resetOrientation"), axes[0], batch(10)]
        let track = MotionTrack(night: night, events: after)
        XCTAssertEqual(track.savedSteps, 1)
        XCTAssertEqual(track.poses, [.left, .unknown])
    }
}

extension NightTests {
    func testCalibrationCollectsAcrossPacketJitterButResetsAtGaps() {
        var buffer = CalibrationBuffer()
        let values: [Int16] = Array(repeating: [0,1000,0], count: 25).flatMap { $0 }
        func packet(_ t: Double, _ source: Double) -> NightEvent {
            NightEvent(time: Stamp(seconds: t), kind: "motion",
                       lastSampleNS: UInt64(source * 1e9), xyzMG: values)
        }
        for i in 1...5 {
            let source = Double(i) + (i.isMultiple(of: 2) ? 0.04 : 0)
            XCTAssertEqual(buffer.append(packet(Double(i), source)), 25)
        }
        XCTAssertEqual(Orientation().readiness(buffer.vectors, age: 0), .ready)
        XCTAssertEqual(buffer.append(packet(5.1, 5)), 0)
        XCTAssertEqual(buffer.append(packet(6, 7)), 25)
        XCTAssertEqual(buffer.lastReset, "sourceGap")
        XCTAssertEqual(buffer.vectors.count, 25)
        XCTAssertEqual(buffer.append(packet(10, 8)), 25)
        XCTAssertEqual(buffer.lastReset, "arrivalGap")
        XCTAssertEqual(buffer.vectors.count, 25)
        XCTAssertEqual(buffer.append(NightEvent(kind: "motionGap")), 0)
        XCTAssertTrue(buffer.vectors.isEmpty)
    }
}

extension NightTests {
    func testReuseRequiresCompleteCalibrationSameStrapAndUprightFit() throws {
        let axes = [[1000,0,0],[0,1000,0],[0,0,1000]].map {
            NightEvent(kind: "axis", xyzMG: $0.map { Int16($0) })
        }
        XCTAssertNil(SavedOrientation(events: Array(axes.prefix(2))))
        XCTAssertNil(SavedOrientation(events: axes + [NightEvent(kind: "resetOrientation")]))
        XCTAssertNil(SavedOrientation(events: [axes[0], axes[1], axes[1]]))
        var saved = try XCTUnwrap(SavedOrientation(events: axes))
        let strap = SavedOrientation.key(UUID())
        let upright = Gravity(1,0,0)
        XCTAssertTrue(saved.matches(strap, upright: upright))
        XCTAssertFalse(saved.matches(strap, upright: Gravity(0,1,0)))
        XCTAssertFalse(saved.matches(strap, upright: -upright))
        saved.strapKey = strap
        let files = NightFiles(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: files.root) }
        try files.write(saved, to: files.calibrationURL)
        let reloaded = try files.read(SavedOrientation.self, files.calibrationURL)
        XCTAssertTrue(reloaded.matches(strap, upright: upright))
        XCTAssertFalse(reloaded.matches(SavedOrientation.key(UUID()), upright: upright))
        XCTAssertEqual(reloaded.orientation?.classify(Array(repeating: Gravity(0,0,-1000), count: 125)), .right)
        XCTAssertTrue(try files.list().isEmpty)
    }
}

extension NightTests {
    func testSensorCadenceLateReuseAndGap() {
        let start = Stamp(seconds: 1000.125)
        func stamp(_ second: Double) -> Stamp { Stamp(seconds: start.seconds + second) }
        let night = Night(start: start, end: stamp(35))
        let axes = [[1000,0,0],[0,1000,0],[0,0,1000]].map {
            NightEvent(time: stamp(25), kind: "axis", xyzMG: $0.map { Int16($0) })
        }
        var frames = [NightEvent]()
        for i in 1...24 where i != 10 {
            let t = Double(i) * 1.418
            let delivery = i == 5 ? t + 1.2 : t
            let values: [Int16] = Array(repeating: [0,1000,0], count: 36).flatMap { $0 }
            frames.append(NightEvent(time: stamp(delivery), kind: "motion",
                                     lastSampleNS: UInt64(t * 1e9), xyzMG: values))
        }
        let split = frames.firstIndex { $0.time.seconds > stamp(25).seconds }!
        frames.insert(contentsOf: axes, at: split)
        let manual = MotionTrack(night: night, events: frames)
        XCTAssertEqual(manual.poses[1], .unknown)
        XCTAssertNil(manual.reusedAtSeconds)
        frames.insert(NightEvent(time: stamp(25), kind: "reusedOrientation"), at: split)
        let reused = MotionTrack(night: night, events: frames)
        XCTAssertEqual(reused.reusedAtSeconds, 25)
        XCTAssertEqual(reused.poses[1], .back)
        XCTAssertEqual(reused.poses[2], .unknown)
        XCTAssertEqual(reused.poses[3], .back)
        XCTAssertEqual(reused.poses[5], .back)
        XCTAssertEqual(reused.poses[6], .unknown)
        XCTAssertEqual(reused.longestGap, 1.418, accuracy: 0.001)
        XCTAssertGreaterThan(reused.provisionalSeconds, 0)
        XCTAssertEqual(Pose.allCases.map(reused.seconds).reduce(0,+), night.duration, accuracy: 0.001)
    }

    func testTimingJitterAndIsolatedOutlierNeverJoinAdjacentPairs() throws {
        let start = Stamp(seconds: 1000.125)
        let night = Night(start: start, end: Stamp(seconds: start.seconds + 300))
        var packets = [NightEvent]()
        for i in 1...300 {
            let delay = i.isMultiple(of: 5) ? 0.85 : 0
            let time = Stamp(seconds: start.seconds + Double(i) + (i == 300 ? 0 : delay))
            packets.append(NightEvent(time: time, kind: "rr", ticks: [1024]))
        }
        let track = MotionTrack(night: night, events: [])
        let clean = RRTrack(night: night, events: packets, motion: track)
        XCTAssertEqual(clean.windows[0].adjacentPairs, 299)
        XCTAssertEqual(clean.windows[0].rmssdMS, 0)
        packets[100].ticks = [1280]
        packets[101].ticks = [768]
        let window = RRTrack(night: night, events: packets, motion: track).windows[0]
        XCTAssertFalse(window.excluded)
        XCTAssertEqual(window.rejectedIntervals, 2)
        XCTAssertEqual(window.adjacentPairs, 295)
        XCTAssertEqual(window.rmssdMS, 0)
        for i in stride(from: 10, to: 290, by: 5) { packets[i].ticks = [1280] }
        XCTAssertNil(RRTrack(night: night, events: packets, motion: track).windows[0].rmssdMS)
    }
}

extension NightTests {
    func testProvisionalPostureNeverEntersComparisons() {
        let start = Stamp(seconds: 1000)
        func stamp(_ t: Double) -> Stamp { Stamp(seconds: start.seconds + t) }
        let night = Night(start: start, end: stamp(310))
        var events = [NightEvent]()
        let motion: [Int16] = Array(repeating: [0,1000,0], count: 25).flatMap { $0 }
        for i in 1...310 {
            let time = stamp(Double(i))
            events.append(NightEvent(time: time, kind: "rr", ticks: [1024]))
            events.append(NightEvent(time: time, kind: "motion", lastSampleNS: UInt64(i) * 1_000_000_000, xyzMG: motion))
            if i == 305 {
                events.append(NightEvent(time: time, kind: "reusedOrientation"))
                for axis: [Int16] in [[1000,0,0],[0,1000,0],[0,0,1000]] {
                    events.append(NightEvent(time: time, kind: "axis", xyzMG: axis))
                }
            }
        }
        let report = NightExport(night: night, events: events)
        XCTAssertEqual(report.motion.provisionalSeconds, 305)
        XCTAssertEqual(report.motion.seconds(.back), 310)
        XCTAssertNil(report.rr.windows[0].stablePose)
        XCTAssertEqual(report.rr.windows[0].bpm, 60)
    }
}
