import SwiftUI

struct NightView: View {
    @StateObject private var recorder = NightRecorder()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var nap = false
    @State private var captureAudio = false

    @State private var entries = [Entry]()
    @State private var editing: Entry?
    @State private var export: LocalJSON?
    @State private var exporting = false
    @State private var readable = false
    private var journal: URL { recorder.files.root.appending(path: "journal") }

    private func load() {
        do {
            let saved = FileManager.default.fileExists(atPath: journal.path)
                ? try recorder.files.read([Entry].self, journal) : []
            let linked = Entry.linked(saved, nights: recorder.nights)
            if saved.map(\.nightID) != linked.map(\.nightID) { try recorder.files.write(linked, to: journal) }
            entries = linked
            readable = true
        } catch {
            readable = false
            recorder.error = "Couldn’t load check-ins."
        }
    }

    private func morning() -> Entry {
        let id = Entry.preceding(Date(), nights: recorder.nights)
        if let id, let saved = entries.first(where: { $0.morning && $0.nightID == id }) { return saved }
        return Entry(morning: true, nightID: id)
    }

    @ViewBuilder private var journalSection: some View {
        Section("Optional check-ins") {
            Button("Morning check-in") { editing = morning() }
            Button("Evening check-in") { editing = Entry(morning: false) }
            NavigationLink("Weekly review") {
                WeekReview(entries: entries, nights: recorder.nights, files: recorder.files)
            }
            if !entries.isEmpty {
                DisclosureGroup("Edit check-ins") {
                    ForEach(entries) { entry in
                        Button(entry.time.wall.formatted() + " · " + entry.title) { editing = entry }
                    }
                }
                Button("Export check-ins to Files") {
                    do { export = try LocalJSON(entries); exporting = true }
                    catch { recorder.error = "Couldn’t prepare export." }
                }
            }
        }.disabled(!readable)
    }

    var body: some View {
        NavigationStack {
            List {
                if !recorder.error.isEmpty { Text(recorder.error).foregroundStyle(.red) }
                if let active = recorder.active {
                    Section("Recording") {
                        Text(active.start.wall, style: .timer)
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            let time = Stamp().seconds
                            let heart = recorder.intervals.current(time)
                            let motion = recorder.samples.current(time)
                            if !heart {
                                Label("Waiting for beat intervals. Check strap contact.", systemImage: "clock")
                            } else if motion && recorder.orientation.next == nil {
                                Label("Position ready · You can lie down and lock the phone.", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            } else {
                                Label("Heart recording active · Position unavailable", systemImage: "heart")
                                if recorder.checkingFit {
                                    Text("For position estimates, stay upright and still until you see Position ready.").bold()
                                }
                            }
                        }.accessibilityIdentifier("bedtimeStatus")
                        Text(recorder.rr)
                        Text(recorder.motion)
                        Label(recorder.audioStatus, systemImage: recorder.microphoneEnabled ? "mic" : "mic.slash")
                            .accessibilityIdentifier("nightAudioStatus")
                        if recorder.microphoneEnabled {
                            Button("Stop microphone only") { recorder.stopMicrophone() }
                                .foregroundStyle(.orange)
                        }
                        DisclosureGroup("Live stream check") {
                            Text("RR intervals · " + recorder.intervals.summary(recorder.now))
                            Text("Notifications without RR · \(recorder.emptyPackets)")
                            Text("Motion samples · " + recorder.samples.summary(recorder.now))
                            Text("Counts since start. Pauses count when data resumes. Refreshes every five seconds.")
                                .font(.caption)
                            #if DEBUG
                            Toggle("USB test status", isOn: $recorder.usb)
                            Text("Shares stream activity, pauses, file writes, stability and calibration progress with your paired Mac while recording. Samples stay on this phone.")
                                .font(.caption)
                            #endif
                        }
                        CalibrationPanel(recorder: recorder)
                        Button("Stop recording", role: .destructive) {
                            recorder.stop()
                            captureAudio = false
                            load()
                            if !active.nap && readable { editing = morning() }
                        }
                    }
                } else {
                    Section {
                        Text("Optional • Stored on this iPhone. Wear a Polar H10 for beat intervals and chest motion, or H9 for intervals only. Keep Bluetooth on and the phone nearby.")
                        if recorder.savedOrientation != nil {
                            Text("Saved torso calibration · Wear the H10 in the same position and stay upright until the app confirms the fit.")
                            Button("Forget saved calibration", role: .destructive) { recorder.forgetOrientation() }
                        }
                        Toggle("Nap", isOn: $nap)
                        Toggle("Record sleep sounds", isOn: $captureAudio)
                            .accessibilityIdentifier("captureSleepAudio")
                        if captureAudio {
                            Text("Records the iPhone microphone, including nearby voices, while you sleep. Audio stays on this phone unless you choose to share. Capture is limited to 12 hours and 1 GB of stored audio. Keep the phone nearby and charging; let anyone nearby know before recording.")
                                .font(.caption)
                        }
                        Button(captureAudio ? "Start recording with microphone" : "Start silent recording") {
                            recorder.start(nap: nap, audio: captureAudio)
                        }
                    }
                    journalSection
                    Section("Recordings") {
                        ForEach(recorder.nights) { night in
                            NavigationLink {
                                NightReport(night: night, files: recorder.files, saveOrientation: recorder.saveOrientation)
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(night.start.wall.formatted())
                                    Text((night.nap ? "Nap" : "Overnight") + (night.interrupted ? " · Interrupted" : ""))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityIdentifier("nightRow")
                            .swipeActions {
                                Button("Delete", role: .destructive) { recorder.delete(night) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Overnight")
            .toolbar {
                if recorder.active == nil { Button("Done") { dismiss() } }
            }
        }
        .onAppear { load() }
        .sheet(item: $editing) { original in
            EntryEditor(entry: original) { entry in
                var updated = entries.filter { $0.id != original.id }
                if let entry { updated.insert(entry, at: 0) }
                do {
                    try recorder.files.write(updated, to: journal)
                    entries = updated
                    return true
                } catch { return false }
            }
        }
        .fileExporter(isPresented: $exporting, document: export, contentType: .json, defaultFilename: "Check-ins") {
            if case .failure = $0 { recorder.error = "Export failed." }
            export = nil
        }
        .interactiveDismissDisabled(recorder.active != nil)
        .onChange(of: phase) { _, value in
            if value == .background { recorder.record(NightEvent(kind: "background"), flush: true) }
        }
    }
}

private struct CalibrationPanel: View {
    @ObservedObject var recorder: NightRecorder
    @State private var confirmReset = false

    var body: some View {
        let orientation = recorder.orientation
        VStack(alignment: .leading, spacing: 10) {
            Text("Optional torso calibration").font(.headline)
            if !recorder.reuseStatus.isEmpty { Text(recorder.reuseStatus).bold() }
            if !orientation.axes.isEmpty {
                Label("Saved · " + orientation.saved, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
            if let pose = orientation.next {
                Text("Step \(orientation.axes.count + 1) of 3 · \(instruction(pose))").bold()
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let state = recorder.readiness(at: Stamp().seconds)
                    if state == .collecting {
                        ProgressView(value: Double(recorder.buffer.vectors.count), total: 125) {
                            Text("Motion samples · \(recorder.buffer.vectors.count) of 125")
                        }
                    }
                    Text(state.guidance).foregroundStyle(state == .ready ? Color.green : Color.primary)
                }
                if let reason = recorder.rejection {
                    Text("Last attempt wasn’t saved. " + reason.guidance)
                        .font(.callout).foregroundStyle(.orange)
                        .accessibilityIdentifier("captureRejection")
                }
                Button("Capture \(pose.rawValue) pose") { recorder.calibrate() }
                    .buttonStyle(.borderedProminent)
            } else {
                Label("Calibration complete · 3 of 3", systemImage: "checkmark.seal.fill").bold()
                Text(CaptureState.complete.guidance)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let pose = recorder.livePose(at: Stamp().seconds)
                    Text("Estimated torso position · " + pose.rawValue.capitalized).bold()
                }
            }
            if !orientation.axes.isEmpty {
                Button("Restart calibration") { confirmReset = true }
                    .buttonStyle(.borderless)
                    .confirmationDialog("Start again with upright? Earlier recorded time is preserved.",
                                        isPresented: $confirmReset, titleVisibility: .visible) {
                        Button("Restart calibration") { recorder.resetOrientation() }
                    }
            }
        }
        .padding(.vertical, 6)
    }

    private func instruction(_ pose: Pose) -> String {
        switch pose {
        case .upright: "Sit upright"
        case .back: "Lie flat on your back"
        case .left: "Lie on your left side, shoulders stacked"
        default: pose.rawValue
        }
    }
}
