import SwiftUI
import AVFoundation
import UIKit
import MediaPlayer

typealias Row = [String: Any]

final class Session: NSObject, ObservableObject, AVAudioPlayerDelegate {
    let core = Core(), strap = Strap(), speech = AVSpeechSynthesizer()
    lazy var practiceTrace = LivePracticeTrace(core:core)
    @Published var signal = "Strap disconnected"
    @Published private(set) var hasLiveIntervals = false
    @Published var title = "Ready"
    @Published var phase = ""
    private var pacerClock = PacerClock()
    private(set) var practiceTiming: PracticeTiming?
    @Published private(set) var finalBreath = false
    func pacerElapsed() -> Double {
        pacerClock.elapsed(at: CACurrentMediaTime())
    }
    @Published var stageSecondsLeft = 0
    var tone = "bells", background = "stream", backgroundLevel = 0.35
    private var isCalibration = false
    private var recheckRate: Double?
    private(set) var isPreview = false
    private var ambienceSamples: [Int16] = [0]
    private var bedOffset = 0
    @Published var active = false
    @Published var paused = false
    @Published var files: [URL] = []
    @Published var ratings: [String:Int] = [:]
    @Published var results = ""
    @Published var error = ""
    var haptics = false
    var completionChime = false
    private var player: AVAudioPlayer?
    private var chimePlayer: AVAudioPlayer?
    private var timer: Timer?
    private var stages: [Row] = [], logs: [Row] = [], packets: [Row] = []
    private var index = 0, id = UUID(), started = Date(), lastPacket = -Double.infinity
    private var signalTimeout: DispatchWorkItem?
    private var intervalTimeout: DispatchWorkItem?
    private var lastInterval = -Double.infinity
    private var interrupted = false
    private let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    var current: Row { stages.indices.contains(index) ? stages[index] : [:] }
    var rateKey: String? { (current["rate"] as? NSNumber)?.stringValue }
    var previousRates: [String] { logs.compactMap { ($0["rate"] as? NSNumber)?.stringValue } }
    var timeLabel: String { isPreview ? "Preview remaining" : isCalibration ? "Stage remaining" : finalBreath ? "Final breath" : "Session remaining" }
    func calibrationReady(at uptime: Double = ProcessInfo.processInfo.systemUptime) -> Bool {
        hasLiveIntervals && uptime-lastInterval < 5
    }
    private func clearIntervals() {
        intervalTimeout?.cancel()
        lastInterval = -.infinity
        if hasLiveIntervals { hasLiveIntervals = false }
    }
    override init() {
        super.init()
        refresh()
        #if DEBUG && targetEnvironment(simulator)
        if let fixture = ProcessInfo.processInfo.environment["CALIBRATION_UI_TEST"] {
            UserDefaults.standard.removeObject(forKey:"practicePace")
            UserDefaults.standard.removeObject(forKey:"useSavedPace")
            let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
            try? Data(fixture.utf8).write(to:url)
            files = [url]
        }
        #endif
        strap.status = { [weak self] message in
            self?.signalTimeout?.cancel()
            self?.signal = message
        }
        strap.receive = { [weak self] in self?.receive($0) }
        strap.signalLost = { [weak self] in self?.clearIntervals(); self?.breakPracticeTrace() }
        let commands = MPRemoteCommandCenter.shared()
        commands.pauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { if let self, self.active && !self.paused { self.pauseResume() } }
            return .success
        }
        commands.playCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { if let self, self.active && self.paused { self.pauseResume() } }
            return .success
        }
        commands.togglePlayPauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.pauseResume() }
            return .success
        }
        commands.nextTrackCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { if let self, self.rateKey != nil { self.advance("skipped") } }
            return .success
        }
        NotificationCenter.default.addObserver(self, selector: #selector(audioInterrupted(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(routeChanged(_:)), name: AVAudioSession.routeChangeNotification, object: nil)
    }
    func refresh() {
        files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys:nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("session-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
    private func receive(_ data: Data) {
        lastPacket = ProcessInfo.processInfo.systemUptime
        let bytes = Array(data)
        var row = core.call("parseHR", [bytes])?.toDictionary() as? Row ?? ["rr":[Int](),"parseError":true]
        let status: String
        if row["parseError"] != nil {status="Could not read heart rate"}
        else if row["contact"] as? Bool == false {status="Check strap contact"}
        else if let bpm=row["bpm"] as? NSNumber, bpm.intValue > 0 {status="Connected · \(bpm.intValue) bpm"}
        else {status="Waiting for heart rate"}
        if signal != status {signal=status}
        if row["parseError"] != nil || row["contact"] as? Bool == false {
            clearIntervals()
        } else if let beats=row["rr"] as? [NSNumber], beats.contains(where:{ $0.intValue > 0 }) {
            intervalTimeout?.cancel()
            lastInterval = lastPacket
            if !hasLiveIntervals { hasLiveIntervals = true }
            let expiry=DispatchWorkItem { [weak self] in self?.clearIntervals() }
            intervalTimeout=expiry
            DispatchQueue.main.asyncAfter(deadline:.now()+5,execute:expiry)
        }
        signalTimeout?.cancel()
        let timeout=DispatchWorkItem { [weak self] in self?.signal="Waiting for heart rate" }
        signalTimeout=timeout
        DispatchQueue.main.asyncAfter(deadline:.now()+4,execute:timeout)
        guard active, !paused, !isPreview, let player else { return }
        if !isCalibration {
            practiceTrace.receive(row,at:player.currentTime)
            return
        }
        row["t"] = player.currentTime
        row["arrivalUptime"] = lastPacket
        row["payloadHex"] = bytes.map {String(format:"%02x",$0)}.joined()
        packets.append(row)
    }
    func start(calibration: Bool, pattern: [Double], minutes: Int, rates: [Double]? = nil, preview: Bool = false, inhalePercent: Int = 40, recheck: Double? = nil) {
        guard !active else {return}
        guard !calibration || preview || calibrationReady() else {
            error="Connect your strap and wait for beat intervals to start calibration."
            return
        }
        if let chimePlayer {
            chimePlayer.stop()
            self.chimePlayer=nil
            try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
        }
        if !calibration && !preview {
            guard (1...60).contains(minutes), pattern.count == 4,
                  pattern.allSatisfy({ (0...60).contains($0) }),
                  pattern[0] > 0, pattern[2] > 0, pattern.reduce(0,+) >= 1 else {
                error = "Check the breathing pattern and session duration."
                return
            }
            practiceTiming = PracticeTiming(pattern:pattern,minutes:minutes)
        } else {
            practiceTiming = nil
        }
        finalBreath = false
        stages = calibration ? PracticePace.plan(core,rates:rates,percent:inhalePercent) :
            [["name":"Practice","seconds":practiceTiming?.seconds ?? Double(minutes*60),"pattern":pattern]]
        guard !stages.isEmpty else {error="Could not load calibration";return}
        recheckRate = recheck
        isCalibration = calibration && !preview
        isPreview = preview
        if preview { stages = [["name":"Preview","seconds":pattern.reduce(0,+),"pattern":pattern]] }
        guard let bed=core.recording(background) else {error="Could not load soundscape";return}
        guard let recordings=core.call("guidanceRecordings",[tone])?.toArray() as? [String],
              !recordings.isEmpty else {error="Could not load guidance tone";return}
        for recording in recordings {
            guard let cue=(recording == background ? bed : core.recording(recording))
            else {error="Could not load guidance tone";return}
            _ = core.call("installSound",[recording,cue])
        }
        ambienceSamples=bed; bedOffset=0
        practiceTrace.reset(duration:practiceTiming?.seconds ?? 0)
        started=Date(); id=UUID(); index=0; logs=[]; ratings=[:]; results=""; error=""
        active=true; paused=false
        playStage()
    }
    private func playStage() {
        packets=[]; interrupted=false
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playback, mode:.default)
            try audio.setActive(true)
            let name = current["name"] as? String ?? "Practice"
            let pattern = current["pattern"] as? [Double]
            let pcm: [Int16]
            if let pattern {
                guard let samples=core.call("cycle",[pattern,tone])?.toArray() as? [NSNumber], !samples.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                pcm=samples.map(\.int16Value)
            } else {
                pcm=[0]
            }
            let seconds=(current["seconds"] as? NSNumber)?.doubleValue ?? 120
            player=try AVAudioPlayer(data:wave(pcm, bed:ambienceSamples, volume:backgroundLevel, seconds:seconds, offset:bedOffset, cycleSeconds:pattern?.reduce(0,+), practice:practiceTiming))
            player?.delegate=self
            guard player?.play()==true else {throw CocoaError(.fileReadUnknown)}
            pacerClock = PacerClock()
            pacerClock.sync(playback: player?.currentTime ?? 0, at: CACurrentMediaTime())
            let trials=stages.filter { $0["rate"] != nil }.count
            let trialIndex=stages.prefix(index+1).filter { $0["rate"] != nil }.count
            title=rateKey.map {"Trial \(trialIndex) of \(trials) · \($0) breaths/min"} ?? name
            MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled = rateKey != nil
            updateNowPlaying()
            if isCalibration {
                let announcement = pattern == nil ? "\(name). Breathe normally." : title
                speech.speak(AVSpeechUtterance(string:announcement))
            }
            tick()
            timer?.invalidate()
            timer=Timer.scheduledTimer(withTimeInterval:0.1,repeats:true){[weak self] _ in self?.tick()}
        } catch {self.error=error.localizedDescription; finish("stopped")}
    }
    private func tick() {
        if practiceTrace.receiving, ProcessInfo.processInfo.systemUptime-lastPacket>3 {breakPracticeTrace()}
        guard !paused, let player else {return}
        let playback = player.currentTime
        if let timing = practiceTiming {
            // AVAudioPlayer can reset its position before delivering completion.
            // Never issue another inhale or haptic while waiting for its delegate.
            guard player.isPlaying, playback < timing.seconds else { return }
            if !finalBreath && playback >= timing.finalStart { finalBreath = true }
        }
        pacerClock.sync(playback: playback, at: CACurrentMediaTime())
        let position = (current["pattern"] as? [Double]).flatMap {core.call("breathPosition",[$0,playback])?.toDictionary()}
        let next = position?["name"] as? String ?? "Breathe normally"
        let remaining = max(0, Int(ceil(player.duration - playback)))
        if remaining != stageSecondsLeft { stageSecondsLeft = remaining }
        if haptics, phase != next, UIApplication.shared.applicationState == .active { UIImpactFeedbackGenerator(style:.soft).impactOccurred() }
        if phase != next { phase = next }
    }
    func pauseResume() {
        guard active, let player else {return}
        breakPracticeTrace()
        if paused {
            do {try AVAudioSession.sharedInstance().setActive(true)} catch {self.error=error.localizedDescription;return}
            guard player.play() else {error="Could not resume audio";return}
            pacerClock.sync(playback: player.currentTime, at: CACurrentMediaTime())
            paused = false
        } else {
            player.pause()
            pacerClock.pause(playback: player.currentTime)
            speech.stopSpeaking(at: .immediate)
            paused = true
            interrupted = true
        }
        updateNowPlaying()
    }
    private func breakPracticeTrace() {
        if let player {practiceTrace.breakSeries(at:player.currentTime)}
    }
    private func updateNowPlaying() {
        guard let player else {return}
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "Resonance",
            MPMediaItemPropertyPlaybackDuration: player.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: paused ? 0.0 : 1.0
        ]
    }
    @objc private func audioInterrupted(_ n: Notification) {
        if (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)==AVAudioSession.InterruptionType.began.rawValue, active, !paused { pauseResume() }
    }
    @objc private func routeChanged(_ n: Notification) {
        if (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)==AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue, active, !paused {pauseResume()}
    }
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        if chimePlayer === player {
            chimePlayer=nil
            try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
            return
        }
        guard self.player === player else {return}
        if !flag {error="Audio stopped unexpectedly"}
        advance(flag ? "completed" : "audio error", stop: !flag)
    }
    func advance(_ outcome: String, stop: Bool = false) {
        guard active else {return}
        guard isCalibration else {finish(outcome);return}
        var stage=current
        stage["elapsedSeconds"] = outcome=="completed" ? current["seconds"] : player?.currentTime
        stage["outcome"]=outcome; stage["interrupted"]=interrupted; stage["rawPackets"]=packets
        bedOffset += Int(((stage["elapsedSeconds"] as? NSNumber)?.doubleValue ?? 0)*12000)
        stage["sound"]=["tone":tone,"background":background,"level":backgroundLevel] as Row
        if let rate=current["rate"], var analysis=core.call("analyze",[packets,current["seconds"] ?? 120,rate])?.toDictionary() as? Row {
            if interrupted || outcome != "completed" || packets.contains(where: {$0["parseError"] != nil}) { analysis["eligible"]=false }
            stage["analysis"]=analysis
        }
        logs.append(stage); save(); index+=1
        player?.stop(); speech.stopSpeaking(at:.immediate)
        paused=false
        if stop || index>=stages.count { finish(stop ? outcome : "completed") } else {playStage()}
    }
    private func finish(_ outcome: String) {
        player?.stop(); player=nil; timer?.invalidate(); timer=nil
        speech.stopSpeaking(at:.immediate)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        if completionChime && outcome=="completed" && !isCalibration && !isPreview,
           let bell=core.recording("bells") {
            let seconds=min(2,Double(bell.count)/12000)
            chimePlayer=try? AVAudioPlayer(data:wave(bell,bed:[0],volume:0,seconds:seconds,offset:0))
            chimePlayer?.delegate=self
            chimePlayer?.volume=0.55
        }
        if chimePlayer?.play() != true {
            chimePlayer=nil
            try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
        }
        if practiceTiming != nil && outcome == "completed" { stageSecondsLeft = 0 }
        active=false; paused=false; phase=""
        let name = isPreview ? "Preview" : isCalibration ? "Calibration" : "Practice"
        title=name+(outcome=="completed" ? " complete" : " stopped")
        if isCalibration {refresh()}
    }
    func save() {
        guard isCalibration, !logs.isEmpty else {return}
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        var record: Row=["schema":1,"id":id.uuidString,"started":ISO8601DateFormatter().string(from:started),"localDay":formatter.string(from:started),"source":"Bluetooth Heart Rate Service notifications when available","rrUnit":"1/1024 s","respiration":"commanded only","stages":logs,"ratings":ratings]
        if let recheckRate { record["recheckRate"] = recheckRate }
        do {
            let data=try JSONSerialization.data(withJSONObject:record,options:[.prettyPrinted,.sortedKeys])
            let url=folder.appendingPathComponent("session-\(Int(started.timeIntervalSince1970))-\(id).json")
            try data.write(to:url,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        } catch {self.error="Save failed: \(error.localizedDescription)"}
    }
}


// Advance between audio callbacks on a monotonic clock. Ignore small playback
// timestamp fluctuations and re-anchor after a stall or interruption.
struct PacerClock {
    private var position = 0.0
    private var anchor: Double?

    func elapsed(at now: Double) -> Double {
        guard let anchor else { return position }
        return position + max(0, now - anchor)
    }

    mutating func sync(playback: Double, at now: Double) {
        guard anchor == nil || abs(playback - elapsed(at: now)) > 0.08 else { return }
        position = playback
        anchor = now
    }

    mutating func pause(playback: Double) {
        position = playback
        anchor = nil
    }
}
