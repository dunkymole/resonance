import SwiftUI
import AVFoundation
import UIKit
import MediaPlayer

typealias Row = [String: Any]

final class Session: NSObject, ObservableObject, AVAudioPlayerDelegate {
    let core = Core(), strap = Strap(), speech = AVSpeechSynthesizer()
    lazy var practiceTrace = LivePracticeTrace(core:core)
    @Published var signal = "Strap disconnected"
    @Published var title = "Ready"
    @Published var phase = ""
    @Published var cycleProgress = 0.0
    @Published var nextCue = ""
    var tone = "bells", background = "stream", backgroundLevel = 0.35
    private var isCalibration = false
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
    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var stages: [Row] = [], logs: [Row] = [], packets: [Row] = []
    private var index = 0, id = UUID(), started = Date(), lastPacket = -Double.infinity
    private var signalTimeout: DispatchWorkItem?
    private var interrupted = false
    private let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    var current: Row { stages.indices.contains(index) ? stages[index] : [:] }
    var rateKey: String? { (current["rate"] as? NSNumber)?.stringValue }
    var previousRates: [String] { logs.compactMap { ($0["rate"] as? NSNumber)?.stringValue } }
    override init() {
        super.init()
        refresh()
        strap.status = { [weak self] message in
            self?.signalTimeout?.cancel()
            self?.signal = message
        }
        strap.receive = { [weak self] in self?.receive($0) }
        strap.signalLost = { [weak self] in self?.breakPracticeTrace() }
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
    func start(calibration: Bool, pattern: [Double], minutes: Int, rates: [Double]? = nil, preview: Bool = false) {
        guard !active else {return}
        let arguments: [Any] = rates.map { [$0] } ?? []
        stages = calibration ? (core.call("plan", arguments)?.toArray() as? [Row] ?? []) : [["name":"Practice","seconds":minutes*60,"pattern":pattern]]
        guard !stages.isEmpty else {error="Could not load calibration";return}
        isCalibration = calibration && !preview
        isPreview = preview
        if preview { stages = [["name":"Preview","seconds":pattern.reduce(0,+),"pattern":pattern]] }
        guard let bed=core.recording(background) else {error="Could not load soundscape";return}
        guard let recording=core.call("guidanceRecording",[tone])?.toString(),
              let cue=(recording == background ? bed : core.recording(recording))
        else {error="Could not load guidance tone";return}
        _ = core.call("installSound",[recording,cue])
        ambienceSamples=bed; bedOffset=0
        practiceTrace.reset(duration:!calibration && !preview ? Double(minutes*60) : 0)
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
            player=try AVAudioPlayer(data:wave(pcm, bed:ambienceSamples, volume:backgroundLevel, seconds:seconds, offset:bedOffset))
            player?.delegate=self
            guard player?.play()==true else {throw CocoaError(.fileReadUnknown)}
            title=rateKey.map {"Trial · \($0) breaths/min"} ?? name
            MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled = rateKey != nil
            updateNowPlaying()
            if isCalibration {
                let announcement = pattern == nil ? "\(name). Breathe normally." : "\(title). Breathe in as the tone rises, and out as it falls."
                speech.speak(AVSpeechUtterance(string:announcement))
            }
            tick()
            timer?.invalidate()
            timer=Timer.scheduledTimer(withTimeInterval:0.1,repeats:true){[weak self] _ in self?.tick()}
        } catch {self.error=error.localizedDescription; finish()}
    }
    private func tick() {
        if practiceTrace.receiving, ProcessInfo.processInfo.systemUptime-lastPacket>3 {breakPracticeTrace()}
        guard !paused, let player else {return}
        let position = (current["pattern"] as? [Double]).flatMap {core.call("breathPosition",[$0,player.currentTime])?.toDictionary()}
        let next = position?["name"] as? String ?? "Breathe normally"
        cycleProgress=position?["cycleProgress"] as? Double ?? 0
        if let name=position?["next"] as? String, let left=position?["left"] as? Double {
            nextCue=String(format:"%@ in %.1f s",name,left)
        } else {nextCue=""}
        if haptics, phase != next, UIApplication.shared.applicationState == .active { UIImpactFeedbackGenerator(style:.soft).impactOccurred() }
        phase=next
    }
    func pauseResume() {
        guard active, let player else {return}
        breakPracticeTrace()
        if paused {
            do {try AVAudioSession.sharedInstance().setActive(true)} catch {self.error=error.localizedDescription;return}
            guard player.play() else {error="Could not resume audio";return}
            paused=false
        } else {player.pause(); speech.stopSpeaking(at:.immediate); paused=true; interrupted=true}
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
        guard self.player === player else {return}
        if !flag {error="Audio stopped unexpectedly"}
        advance(flag ? "completed" : "audio error", stop: !flag)
    }
    func advance(_ outcome: String, stop: Bool = false) {
        guard active else {return}
        guard isCalibration else {finish();return}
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
        if stop || index>=stages.count { finish() } else {playStage()}
    }
    private func finish() {
        player?.stop(); player=nil; timer?.invalidate(); timer=nil
        speech.stopSpeaking(at:.immediate)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
        active=false; paused=false; phase=""; title="Session ended"
        if isCalibration {refresh()}
    }
    func save() {
        guard isCalibration, !logs.isEmpty else {return}
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let record: Row=["schema":1,"id":id.uuidString,"started":ISO8601DateFormatter().string(from:started),"localDay":formatter.string(from:started),"source":"Bluetooth Heart Rate Service notifications when available","rrUnit":"1/1024 s","respiration":"commanded only","stages":logs,"ratings":ratings]
        do {
            let data=try JSONSerialization.data(withJSONObject:record,options:[.prettyPrinted,.sortedKeys])
            let url=folder.appendingPathComponent("session-\(Int(started.timeIntervalSince1970))-\(id).json")
            try data.write(to:url,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        } catch {self.error="Save failed: \(error.localizedDescription)"}
    }
}

