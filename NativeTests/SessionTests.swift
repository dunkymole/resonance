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

