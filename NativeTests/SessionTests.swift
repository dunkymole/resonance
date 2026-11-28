import XCTest
@testable import Resonance

final class SessionTests: XCTestCase {
    @MainActor func testPracticePausesAndSavesOriginalPackets() throws {
        let session = Session()
        session.start(calibration:false,pattern:[2.1,0,3.2,0],minutes:1)
        XCTAssertTrue(session.active, session.error)
        session.strap.receive(Data([0x10,60,0,4,128,3]))
        session.pauseResume()
        XCTAssertTrue(session.paused)
        session.strap.receive(Data([0x10,60,0,4]))
        session.pauseResume()
        session.advance("stopped",stop:true)
        XCTAssertFalse(session.active)
        XCTAssertEqual(session.error,"")
        let url=try XCTUnwrap(session.files.first)
        defer {try? FileManager.default.removeItem(at:url)}
        let record=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? Row)
        let stages=try XCTUnwrap(record["stages"] as? [Row])
        let packets=try XCTUnwrap(stages.first?["rawPackets"] as? [Row])
        XCTAssertEqual(packets.count,1)
        XCTAssertEqual(packets.first?["rr"] as? [Int],[1024,896])
        XCTAssertEqual(session.practiceTrace.points.compactMap(\.hr),[60])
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
        chart.breakSeries(at:45.1)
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

