import XCTest
@testable import Resonance

final class SessionTests: XCTestCase {
    func testBundledAudioCreditsLoad() throws {
        let credits = try AudioCredit.load()
        XCTAssertFalse(credits.isEmpty)
        for recording in credits {
            XCTAssertNotNil(Bundle.main.url(forResource: recording.asset, withExtension: "pcm", subdirectory: "Sounds"))
            XCTAssertFalse(recording.uses.isEmpty)
        }
    }

    @MainActor func testCalibrationRequiresRecentBeatIntervals() {
        let session=Session()
        session.strap.receive(Data([0,60]))
        session.start(calibration:true,pattern:[4,0,6,0],minutes:1)
        XCTAssertFalse(session.active)
        XCTAssertFalse(session.calibrationReady())
        session.strap.receive(Data([0x10,60,0,4]))
        session.strap.receive(Data([0,60]))
        XCTAssertTrue(session.calibrationReady())
        XCTAssertFalse(session.calibrationReady(at:ProcessInfo.processInfo.systemUptime+6))
        session.strap.receive(Data([0x04,60]))
        XCTAssertFalse(session.calibrationReady())
        session.strap.receive(Data([0x10,60,0,4]))
        session.strap.signalLost()
        XCTAssertFalse(session.calibrationReady())
        session.start(calibration:false,pattern:[4,0,6,0],minutes:1,preview:true)
        XCTAssertTrue(session.active,session.error)
        XCTAssertEqual(session.timeLabel,"Preview remaining")
        XCTAssertNil(session.practiceTiming)
        XCTAssertEqual(session.current["seconds"] as? Double,10)
        session.advance("completed")
        XCTAssertEqual(session.title,"Preview complete")
    }
    @MainActor func testStableHeartRateStatusAcrossPacketTypes() {
        let session=Session()
        session.strap.receive(Data([0x10,60,0,4]))
        let status=session.signal
        XCTAssertEqual(status,"Connected · 60 bpm")
        session.strap.receive(Data([0,60]))
        XCTAssertEqual(session.signal,status)
        session.strap.receive(Data([0x04,60]))
        XCTAssertEqual(session.signal,"Check strap contact")
    }

    @MainActor func testPracticeStopsWithoutSaving() throws {
        let session = Session()
        session.tone="rainstick"
        let before=session.files
        session.start(calibration:false,pattern:[2.1,0,3.2,0],minutes:1)
        XCTAssertTrue(session.active, session.error)
        XCTAssertFalse(session.speech.isSpeaking)
        XCTAssertEqual(session.practiceTrace.duration,63.6,accuracy:0.0001)
        XCTAssertEqual(session.current["seconds"] as? Double,63.6)
        session.strap.receive(Data([0x10,60,0,4,128,3]))
        session.pauseResume()
        XCTAssertTrue(session.paused)
        session.strap.receive(Data([0x10,60,0,4]))
        session.pauseResume()
        session.advance("stopped",stop:true)
        XCTAssertFalse(session.active)
        XCTAssertEqual(session.title,"Practice stopped")
        XCTAssertEqual(session.error,"")
        XCTAssertEqual(session.practiceTrace.points.compactMap(\.hr),[60])
        session.refresh()
        XCTAssertEqual(session.files,before)
    }

    @MainActor func testCalibrationKeepsOriginalPackets() throws {
        let session=Session()
        session.tone="shorewash"
        let before=Set(session.files)
        session.strap.receive(Data([0x10,60,0,4]))
        session.start(calibration:true,pattern:[4,0,6,0],minutes:1)
        XCTAssertTrue(session.active,session.error)
        XCTAssertEqual(session.timeLabel,"Stage remaining")
        XCTAssertNil(session.practiceTiming)
        session.strap.signalLost()
        XCTAssertFalse(session.hasLiveIntervals)
        XCTAssertTrue(session.active)
        XCTAssertEqual(session.current["name"] as? String,"Settle")
        session.strap.receive(Data([0x10,60,0,4,128,3]))
        session.pauseResume()
        session.strap.receive(Data([0x10,60,0,4]))
        session.advance("stopped",stop:true)
        let url=try XCTUnwrap(session.files.first{!before.contains($0)})
        defer {try? FileManager.default.removeItem(at:url)}
        let record=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? Row)
        let stages=try XCTUnwrap(record["stages"] as? [Row])
        let packets=try XCTUnwrap(stages.first?["rawPackets"] as? [Row])
        XCTAssertEqual(packets.count,1)
        XCTAssertEqual(packets.first?["rr"] as? [Int],[1024,896])
        XCTAssertTrue(session.practiceTrace.points.isEmpty)
        XCTAssertEqual(stages.first?["interrupted"] as? Bool,true)
        XCTAssertNil(record["notes"])
    }

    func testPracticeChartUsesSharedRollingModelAndBreaksAtPause() throws {
        let chart=LivePracticeTrace(core:Core())
        chart.reset(duration:120)
        for second in 1...45 {
            chart.receive(["bpm":60,"rr":[1024],"contact":true],at:Double(second))
        }
        let before=try XCTUnwrap(chart.points.last)
        XCTAssertEqual(before.hr,60)
        XCTAssertEqual(before.hrv,0)
        XCTAssertEqual(chart.hrvState,"ready")
        XCTAssertEqual(chart.displayHRV,0)
        chart.receive(["bpm":60,"rr":[Int]()],at:45.5)
        XCTAssertNil(chart.points.last?.hrv)
        XCTAssertEqual(chart.displayHRV,0)
        chart.breakSeries(at:45.6)
        XCTAssertNil(chart.displayHRV)
        XCTAssertFalse(chart.receiving)
        chart.receive(["bpm":61,"rr":[1000],"contact":true],at:46.2)
        let after=try XCTUnwrap(chart.points.last)
        XCTAssertNotEqual(before.hrSegment,after.hrSegment)
        XCTAssertNil(after.hrv)
        chart.reset(duration:0)
        chart.receive(["bpm":60,"rr":[1024]],at:1)
        XCTAssertTrue(chart.points.isEmpty)
    }
}


extension SessionTests {
    func testBreathingReviewUsesLatestCompletedTrialPerDay() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func record(_ day: String, _ outcome: String, _ comfort: Int?) throws -> URL {
            let url = root.appending(path: UUID().uuidString)
            let stages: [Row] = [6,5].map { rate in
                let analysis: Row = ["eligible": true, "amplitude": rate == 6 ? 8 : 4,
                                     "concentration": rate == 6 ? 0.8 : 0.4, "coverage": 1.0]
                return ["rate": rate, "outcome": outcome, "analysis": analysis]
            }
            let row: Row = ["started": day + "T08:00:00Z", "localDay": day,
                            "ratings": comfort.map { ["6": $0, "5": $0] } ?? [:], "stages": stages]
            try JSONSerialization.data(withJSONObject: row).write(to: url)
            return url
        }
        let files = try [record("2026-03-03","stopped",1), record("2026-03-02","completed",5),
                         record("2026-03-02","completed",1), record("2026-03-01","completed",5)]
        let review = try await CalibrationReview.load(files: files)
        XCTAssertEqual(review.days, ["2026-03-02","2026-03-01"])
        XCTAssertEqual(review.rate, 6)
        XCTAssertEqual(review.details.count, 4)
        XCTAssertEqual(review.repeatRates, [5,6])
        let unrated = try await CalibrationReview.load(files: [
            record("2026-03-02","completed",nil), record("2026-03-01","completed",0)])
        XCTAssertEqual(unrated.rate, 6)
        XCTAssertEqual(unrated.choices, [6,5])
        XCTAssertEqual(unrated.repeatRates, [5,6])
        XCTAssertTrue(unrated.details.allSatisfy { $0.contains("unrated") })
        let rejected = try await CalibrationReview.load(files: [
            record("2026-03-02","completed",2), record("2026-03-01","completed",nil)])
        XCTAssertNil(rejected.rate)
        XCTAssertTrue(rejected.choices.isEmpty)
        XCTAssertTrue(rejected.repeatRates.isEmpty)
    }
}

extension SessionTests {
    func testPacerClockBetweenTicksAndAcrossPause() {
        var clock = PacerClock()
        clock.sync(playback: 9.95, at: 100)
        for frame in 1...12 {
            let delta = Double(frame) / 120
            XCTAssertEqual(clock.elapsed(at: 100 + delta), 9.95 + delta, accuracy: 0.00001)
        }
        clock.sync(playback: 10.04, at: 100.1)
        XCTAssertEqual(clock.elapsed(at: 100.1), 10.05, accuracy: 0.00001)
        clock.pause(playback: 10.06)
        XCTAssertEqual(clock.elapsed(at: 120), 10.06)
        clock.sync(playback: 10.06, at: 120)
        XCTAssertEqual(clock.elapsed(at: 120.5), 10.56, accuracy: 0.00001)
        clock.sync(playback: 10.6, at: 125)
        XCTAssertEqual(clock.elapsed(at: 125), 10.6)
    }
}

extension SessionTests {
    func testSplitPlanAndRecheckPreserveCycle() throws {
        let core = Core()
        let pace = PracticePace(rate:4.5,tested:40)
        XCTAssertEqual(pace.neighbors,[5,4.5,4])
        for percent in [30,40,47,50,60,70] {
            for rates in [[6.5,6,5.5,5,4.5],pace.neighbors] {
                let plan = PracticePace.plan(core,rates:rates,percent:percent)
                let trials = plan.filter { $0["rate"] != nil }
                XCTAssertEqual(trials.count,rates.count)
                for (stage,rate) in zip(trials,rates) {
                    let p = try XCTUnwrap(stage["pattern"] as? [Double])
                    XCTAssertEqual(p.reduce(0,+),60/rate,accuracy:1e-12)
                    XCTAssertEqual(p[0]/(p[0]+p[2]),Double(percent)/100,accuracy:1e-12)
                    XCTAssertEqual(stage["inhalePercent"] as? Int,percent)
                    XCTAssertEqual(PracticePace.recover(rate:rate,pattern:p),percent)
                }
            }
        }
        XCTAssertEqual(PracticePace.recover(rate:5.5,pattern:[30/5.5,0,30/5.5,0]),50)
        XCTAssertNil(PracticePace.recover(rate:5.5,pattern:nil))
        XCTAssertNil(PracticePace.recover(rate:5.5,pattern:[5,0,5,0]))
    }

    func testAudioCycleBoundariesDoNotAccumulateRounding() {
        let period = 60.0/6.5
        var cue = [Int16](repeating:0,count:Int((period*12000).rounded()))
        cue[0] = 100
        let data = wave(cue,bed:[0],volume:0,seconds:120,offset:0,cycleSeconds:period)
        for cycle in 1...12 {
            let index = Int((Double(cycle)*period*12000).rounded())
            XCTAssertEqual(data[44+2*index],100)
        }
    }

    func testOnlyCompareTrialsAtSameSplit() async throws {
        let dir = URL.temporaryDirectory.appending(path:UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let files = try [40,50,40].enumerated().map { i,pct in
            let url = dir.appending(path:String(i))
            let stage: Row = ["rate":6,"pattern":PracticePace(rate:6,tested:pct).pattern(pct),"outcome":"completed"]
            let record: Row = ["started":"2026-01-0\(3-i)","ratings":[String:Int](),"stages":[stage]]
            try JSONSerialization.data(withJSONObject:record).write(to:url)
            return url
        }
        let result = try await CalibrationReview.load(files:files)
        XCTAssertEqual(result.days,["2026-01-03","2026-01-01"])
        XCTAssertEqual(result.split,40)
    }
}

extension SessionTests {
    func testPracticeSplitLimitsAndLegacyDrafts() throws {
        for (tested,low,high) in [(30,30,40),(32,30,42),(40,30,50),(46,36,56),
                                  (50,40,60),(55,45,65),(68,58,70),(70,60,70)] {
            let pace = PracticePace(rate:4.5,tested:tested)
            XCTAssertEqual(pace.limits,low...high)
            for draft in -1...101 {
                let split = pace.bounded(draft)
                XCTAssertEqual(split,min(high,max(low,draft)))
                XCTAssertEqual(pace.pattern(split).reduce(0,+),60.0/4.5,accuracy:1e-12)
                XCTAssertEqual(pace.offersRecheck(draft),abs(tested-split)>5)
            }
            XCTAssertEqual(pace.tested,tested)
        }
        let legacy = try JSONDecoder().decode(PracticePace.self,from:Data(#"{"rate":5}"#.utf8))
        XCTAssertNil(legacy.knownSplit)
        XCTAssertEqual(legacy.limits,40...60)
        XCTAssertEqual(legacy.bounded(70),60)
        XCTAssertTrue(legacy.offersRecheck(50))
    }
}

extension SessionTests {
    func testWholeBreathFinishBoundaries() {
        for (pattern,minutes,expected) in [
            ([4.0,0,6,0],5,300.0), ([5,1,6,2],1,70), ([4,0,7,0],1,66),
            ([2.1,0,3.2,0],1,63.6), ([1.1,0.2,3.6,0.1],1,60)
        ] {
            let timing = PracticeTiming(pattern:pattern,minutes:minutes)
            XCTAssertEqual(timing.seconds,expected,accuracy:0.000001)
            XCTAssertLessThan(timing.finalStart,Double(minutes*60))
            XCTAssertEqual(timing.progress(at:timing.finalStart),0)
            XCTAssertEqual(timing.progress(at:timing.seconds),1)
            XCTAssertEqual(timing.progress(at:timing.seconds+2),1)
        }
        for rate in [4.5,5,5.5,6,6.5] {
            for percent in 30...70 {
                let pattern = PracticePace(rate:rate,tested:percent).pattern(percent)
                for minutes in [1,2,5,60] {
                    let timing = PracticeTiming(pattern:pattern,minutes:minutes)
                    let expected = ceil(rate * Double(minutes)) * 60 / rate
                    XCTAssertEqual(timing.seconds,expected,accuracy:0.5/12000 + 1e-9)
                }
            }
        }
    }

    func testPracticeAudioFinishesWithoutNextAttack() {
        let timing = PracticeTiming(pattern:[5,1,6,2],minutes:1)
        var cue = [Int16](repeating:0,count:14*12000)
        cue[0] = 3000
        cue[12*12000] = 2000
        func render(_ volume: Double) -> [Int16] {
            let data = wave(cue,bed:[1000],volume:volume,seconds:timing.seconds,offset:0,practice:timing)
            XCTAssertEqual(data.count,44+timing.frames*2)
            return data.dropFirst(44).withUnsafeBytes { Array($0.bindMemory(to:Int16.self)) }
        }
        let quiet = render(0)
        XCTAssertEqual(quiet.filter { $0 == 3000 }.count,4) // first attack fades in
        XCTAssertEqual(quiet[68*12000],2000)
        XCTAssertTrue(quiet.suffix(23999).allSatisfy { $0 == 0 })
        let layered = render(0.5)
        XCTAssertEqual(layered[67*12000],500)
        XCTAssertEqual(layered[68*12000+6000],250,accuracy:1)
        XCTAssertEqual(layered.last,0)
        XCTAssertGreaterThan(layered[68*12000],2000)
    }
}
