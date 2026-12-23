import XCTest
import AVFoundation
@testable import Resonance

final class NightAudioTests: XCTestCase {
    func testSegmentOffsetAndClipRange() throws {
        let night = Night(start: Stamp(wall: Date(timeIntervalSince1970: 1_799_000_000), seconds: 100))
        let segment = NightAudioSegment(start: Stamp(wall: night.start.wall.addingTimeInterval(30), seconds: 130, zone: "Europe/Zurich"))
        XCTAssertEqual(segment.offset(in: night), 30)
        XCTAssertTrue(segment.filename.contains("+0100"))
        XCTAssertEqual(segment.clipRange(from: 12, playableDuration: 60), 12...42)
        XCTAssertEqual(segment.clipRange(from: 55, playableDuration: 60), 55...60)
        XCTAssertNil(segment.clipRange(from: 60, playableDuration: 60))
        XCTAssertNil(segment.clipRange(from: -1, playableDuration: 60))
        XCTAssertNil(segment.clipRange(from: .nan, playableDuration: 60))
    }

    func testLouderMomentsAreSeparatedAndIgnoreSilence() {
        XCTAssertEqual(NightAudioExport.louderMoments([0,0.1,0.2], duration: 60), [])
        let indices = NightAudioExport.louderMoments([0.8,0.9,0.8,0,0.7,0,0.6,0,0.5,0,0.4,0], duration: 60)
        XCTAssertEqual(indices.count, 3)
        XCTAssertTrue(zip(indices, indices.dropFirst()).allSatisfy { $1 - $0 >= 15 })
    }

    func testManifestRecoveredAudioAndClip() async throws {
        let files = NightFiles(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: files.root) }
        let night = Night()
        let audio = NightAudioFiles(files: files, nightID: night.id)
        var segment = NightAudioSegment(start: night.start)
        try audio.save(segment)
        XCTAssertTrue(audio.list().isEmpty)
        let url = audio.file(segment)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 32000,
                                        AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48_000]
        do {
            let writer = try AVAudioFile(forWriting: url, settings: settings)
            let sample = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: 160_000))
            sample.frameLength = sample.frameCapacity
            let channel = try XCTUnwrap(sample.floatChannelData?[0])
            for i in 0..<Int(sample.frameLength) {
                channel[i] = (i >= 32_000 && i < 64_000 ? 0.4 : 0.0001) * sin(Float(i) * 0.08)
            }
            try writer.write(from: sample)
        }
        try audio.protect(segment)
        let recovered = try XCTUnwrap(audio.list().first)
        XCTAssertEqual(recovered.id, segment.id)
        XCTAssertEqual(try XCTUnwrap(recovered.duration), 5, accuracy: 0.2)
        segment.duration = recovered.duration
        try audio.save(segment)
        XCTAssertEqual(audio.list().count, 1)
        let overview = NightAudioExport.overview(url, columns: 5)
        XCTAssertEqual(overview.count, 5)
        XCTAssertGreaterThan(overview[1], overview[4])
        let clip = try await NightAudioExport.clip(url, range: 1...3, start: segment.start.wall, zone: segment.start.zone)
        defer { try? FileManager.default.removeItem(at: clip) }
        XCTAssertNotEqual(clip, url)
        let playable = try AVAudioPlayer(contentsOf: clip)
        XCTAssertEqual(playable.duration, 2, accuracy: 0.2)
        // Deleting just audio preserves the rest of the night directory.
        let eventFile = files.folder(night.id).appending(path: "night")
        try files.write(night, to: eventFile)
        try FileManager.default.removeItem(at: audio.directory)
        XCTAssertTrue(audio.list().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: eventFile.path))
    }
}
