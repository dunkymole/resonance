import SwiftUI

@main struct ResonanceApp: App {
    init() {
        if let savedTone = UserDefaults.standard.string(forKey:"tone"),
           !["bells","keys","rainstick","shorewash"].contains(savedTone) {
            UserDefaults.standard.set("bells",forKey:"tone")
        }
    }
    var body: some Scene { WindowGroup { PracticeView() } }
}

struct PracticeView: View {
    @StateObject private var session = Session()
    @AppStorage("inhale") private var inhale = 4.0
    @AppStorage("exhale") private var exhale = 6.0
    @AppStorage("holdIn") private var holdIn = 0.0
    @AppStorage("holdOut") private var holdOut = 0.0
    @AppStorage("minutes") private var minutes = 5
    @AppStorage("haptics") private var haptics = false
    @AppStorage("completionChime") private var completionChime = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum Focus: Hashable { case preview, pause }
    @AccessibilityFocusState private var focus: Focus?
    @AppStorage("practiceTheme") private var theme = PracticeTheme.tide
    @AppStorage("showPracticeTrace") private var showPracticeTrace = true
    @AppStorage("tone") private var tone = "bells"
    @AppStorage("background") private var background = "stream"
    @AppStorage("backgroundLevel") private var backgroundLevel = 0.35
    @State private var calibrating = false
    @State private var comparison = ""
    @State private var suggested: Double?
    @State private var retest: [Double] = []
    var body: some View {
        NavigationStack {
            List {
                if session.hasLiveIntervals && !session.active {
                    Picker("Session mode",selection:$calibrating) {
                        Text("Practice").tag(false); Text("Calibration").tag(true)
                    }.pickerStyle(.segmented)
                }
                Section {
                    if !session.active || (calibrating && !session.isPreview) {
                        Text(session.title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    }
                    if session.active {
                        if let pattern=session.current["pattern"] as? [Double] {
                            BreathDial(pattern:pattern, progress:session.cycleProgress,
                                       phase:session.paused ? "Paused" : session.phase,
                                       secondsLeft:session.stageSecondsLeft, timeLabel:session.timeLabel,
                                       showMotion:!reduceMotion, theme:theme)
                        } else {
                            VStack(spacing:4) {
                                Text(session.paused ? "Paused" : session.phase).font(.largeTitle.weight(.semibold))
                                RemainingTime(label:session.timeLabel,seconds:session.stageSecondsLeft)
                            }.frame(maxWidth:.infinity)
                        }
                        Button(session.paused ? "Resume" : "Pause") {session.pauseResume()}
                            .accessibilityFocused($focus,equals:.pause)
                        if session.rateKey != nil {Button("Skip this rate") {session.advance("skipped")}}
                        Button(session.isPreview ? "Stop preview" : "Stop", role:.destructive) {session.advance("stopped",stop:true)}
                        if !calibrating && !session.isPreview && showPracticeTrace {
                            PracticeTraceView(trace:session.practiceTrace,theme:theme,paused:session.paused)
                        }
                    } else {
                        if !calibrating {
                            LabeledContent("Session duration", value:"\(minutes) min")
                            Slider(value:Binding(get:{Double(minutes)},set:{minutes=Int($0.rounded())}),in:1...60,step:1) {
                                Text("Session duration")
                            }.accessibilityValue(Text("\(minutes) minutes"))
                            Text(patternSummary).font(.subheadline)
                        } else {
                            Text("Allow 21 minutes. Compare five breathing rates today, then repeat promising rates on another day.")
                            Text(session.signal).monospacedDigit()
                        }
                        Button(calibrating ? "Start calibration" : "Start practice") {start(calibrating)}
                            .disabled(calibrating && !session.hasLiveIntervals)
                        Button("Preview one breath") {start(false,preview:true)}
                            .accessibilityFocused($focus,equals:.preview)
                        DisclosureGroup("How to breathe") {
                            Text("Sit comfortably or lie down. Try one breath with the sound on, then close your eyes if you like.")
                            Text("As the inhale cue begins, breathe in gently through your nose. At the exhale cue, breathe out slowly through lightly pursed lips, as though you’re making a candle flame flicker. Keep each breath easy. If following the cue feels like a stretch, return to your usual breathing.")
                        }
                        Text(guidanceDescription)
                    }
                }
                .listRowBackground(theme.pacer)
                .foregroundStyle(.white)
                .tint(theme.primary)
                .buttonStyle(PacerButtonStyle(theme:theme))
                if !calibrating || session.active {
                    Section("Polar H9 / H10") {
                        if !session.hasLiveIntervals && !calibrating {
                            Text("Find a pace for resonance breathing. A Polar H9 or H10 shows which breathing pace brings out a stronger, more regular rise and fall in your heart rate. If that response repeats on another day and the pace feels comfortable, save it for daily practice.")
                                .font(.subheadline)
                        }
                        if session.signal != "Strap disconnected" || calibrating {
                            Text(session.signal).monospacedDigit()
                        }
                        if !session.hasLiveIntervals && !session.strap.isConnectingOrConnected {
                            Button(calibrating ? "Reconnect strap" : "Connect strap") {session.strap.connect()}
                        }
                        if session.hasLiveIntervals && !calibrating {
                            Toggle("Show live heart chart",isOn:$showPracticeTrace)
                        }
                    }
                }
                if !session.active {
                    Section("Sound") {
                        Picker("Guidance tone",selection:$tone) {
                            Text("Soft bells").tag("bells"); Text("Shore wash").tag("shorewash"); Text("Warm keys").tag("keys")
                            Text("Rainstick").tag("rainstick")
                        }
                        Picker("Background loop",selection:$background) {
                            Text("Babbling stream").tag("stream"); Text("Ocean waves").tag("ocean")
                            Text("Soft rain").tag("rain")
                            Text("Rainforest birds & insects").tag("forest"); Text("None").tag("off")
                        }
                        Slider(value:$backgroundLevel,in:0...1) {Text("Background volume")}
                        Toggle("Chime when practice ends",isOn:$completionChime)
                    }
                    Section(calibrating ? "Guidance" : "Daily pattern") {
                        if !calibrating {
                            duration("Inhale", $inhale, 0.5...15)
                            duration("Hold after inhale", $holdIn, 0...10)
                            duration("Exhale", $exhale, 0.5...15)
                            duration("Hold after exhale", $holdOut, 0...10)
                        }
                        Toggle("Haptic cues while unlocked",isOn:$haptics)
                    }
                    Section {
                        DisclosureGroup("What is resonance breathing?") {
                            Text("Your heart usually speeds up a little as you breathe in and slows as you breathe out. At a particular slow pace, that rhythm can line up with the reflex that keeps blood pressure steady. The rise and fall in heart rate becomes more pronounced. This is called resonance.")
                            Text("For many people that pace is near six breaths a minute. Five seconds in and five seconds out is one example. Calibration helps you find a pace that feels comfortable and produces a repeatable response on your chest strap.")
                            Text("Why practise? Slow breathing may help you feel calmer. Across studies of breathing exercises, people reported modest reductions in stress on average. The clearest immediate effect of resonance breathing is a stronger heart-rate rhythm during practice. How relaxed you feel can vary from day to day.")
                            Link("How resonance works", destination: URL(string: "https://pmc.ncbi.nlm.nih.gov/articles/PMC7578229/")!)
                            Link("Research on breathing and stress", destination: URL(string: "https://pubmed.ncbi.nlm.nih.gov/36624160/")!)
                        }
                        if calibrating {
                            Text("Compare the heart-rate rhythm at each paced breathing rate. The strap measures your heartbeats; the pacer sets the breathing target.")
                            Text("Rate comfort during each rest or after the session.")
                        }
                    }
                }
                if calibrating && !session.previousRates.isEmpty {
                    Section("Comfort after each trial") {
                        ForEach(session.previousRates,id:\.self) {key in
                            Picker("\(key) breaths/min",selection:Binding(get:{session.ratings[key] ?? 0},set:{session.ratings[key]=$0; session.save()})) {
                                Text("Unrated").tag(0)
                                ForEach(1...5,id:\.self) {Text("\($0)"+($0==1 ? " · uncomfortable" : $0==5 ? " · easy" : "")).tag($0)}
                            }
                        }
                    }
                }
                if !session.active {
                    if calibrating {
                        Section("Results") {
                            Button("Compare saved calibrations") {
                                var history: [Row] = []
                                for url in session.files {
                                    do {
                                        let data=try Data(contentsOf:url)
                                        if let row=try JSONSerialization.jsonObject(with:data) as? Row {history.append(row)}
                                    } catch {session.error="Could not read \(url.lastPathComponent)";return}
                                }
                                let report=session.core.call("compare",[history])?.toDictionary()
                                comparison=report?["text"] as? String ?? "Unable to compare"
                                suggested=report?["rate"] as? Double
                                retest=report?["retest"] as? [Double] ?? []
                            }
                            if !comparison.isEmpty { Text(comparison) }
                            if !retest.isEmpty {
                                Button("Repeat promising rates in reverse order") { start(true, rates:retest) }
                                    .disabled(!session.hasLiveIntervals)
                            }
                            if let suggested {
                                Button("Save suggested daily pattern") {
                                    inhale=(300/suggested).rounded()/10;exhale=inhale;holdIn=0;holdOut=0;calibrating=false
                                }
                            }
                        }
                    }
                }
                if !session.error.isEmpty {Text(session.error).foregroundStyle(.red)}
                if !session.active {
                    NavigationLink("Audio credits") { AudioCreditsView() }
                        .font(.footnote)
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.page)
            .navigationTitle("Resonance")
            .toolbar {
                ToolbarItem(placement:.topBarTrailing) {
                    Menu {
                        Picker("Theme",selection:$theme) {
                            ForEach(PracticeTheme.allCases,id:\.self) { choice in Text(choice.name).tag(choice) }
                        }
                    } label: { Label("Theme",systemImage:"paintpalette") }
                }
            }
        }
        .tint(theme.accent)
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .onChange(of:calibrating) { _,_ in session.title="Ready";session.error="" }
        .onChange(of:session.hasLiveIntervals) { _,ready in
            if !ready && !session.active { calibrating=false }
        }
        .onChange(of:session.active) { _,active in
            if active {focus = .pause} else if session.isPreview {focus = .preview}
            if !active && !session.hasLiveIntervals { calibrating=false }
        }
    }
    private var patternSummary: String {
        let parts=[("in",inhale),("hold",holdIn),("out",exhale),("hold",holdOut)]
        return parts.filter { $0.1>0 }.map { label,seconds in
            "\(seconds.formatted(.number.precision(.fractionLength(0...1)))) s \(label)"
        }.joined(separator:" · ")
    }
    private var guidanceDescription: String {
        switch tone {
        case "bells": return "Breathe in on the higher bell and out on the lower bell. A deeper bell marks a hold."
        case "shorewash": return "Breathe in with the brighter chord and out with the deeper chord."
        case "rainstick": return "Breathe in as the rainstick grows brighter. Breathe out as it grows softer and lower."
        default: return "Breathe in with the rising tone and out with the falling tone. Holds have a steady tone."
        }
    }
    private func start(_ calibration: Bool, rates: [Double]? = nil, preview: Bool = false) {
        comparison=""; suggested=nil; retest=[]
        session.haptics=haptics
        session.completionChime=completionChime
        session.tone=tone;session.background=background;session.backgroundLevel=backgroundLevel
        session.start(calibration:calibration,pattern:[inhale,holdIn,exhale,holdOut],minutes:minutes,rates:rates,preview:preview)
    }
    private func duration(_ name:String,_ value:Binding<Double>,_ range:ClosedRange<Double>) -> some View {
        Stepper("\(name) · \(value.wrappedValue,specifier:"%.1f") s",value:value,in:range,step:0.1)
    }
}

private struct RemainingTime: View {
    let label: String
    let seconds: Int
    var body: some View {
        VStack(spacing:1) {
            Text(label).font(.caption)
            Text(String(format:"%d:%02d",seconds/60,seconds%60)).monospacedDigit()
        }.accessibilityElement(children:.ignore)
         .accessibilityLabel(Text(label)).accessibilityValue(Text("\(seconds) seconds"))
    }
}

private struct BreathDial: View {
    let pattern: [Double]
    let progress: Double
    let phase: String
    let secondsLeft: Int
    let timeLabel: String
    let showMotion: Bool
    let theme: PracticeTheme
    @ScaledMetric(relativeTo:.largeTitle) var phaseSize: CGFloat = 38
    var body: some View {
        ZStack {
            Canvas { context, size in
                let centre = CGPoint(x:size.width/2, y:size.height/2)
                let radius = min(size.width,size.height)/2 - 12
                let total = pattern.reduce(0,+)
                guard radius > 0, total > 0 else { return }
                var start = 0.0
                for (index, seconds) in pattern.enumerated() where seconds > 0 {
                    let sweep = seconds/total * 360
                    let inset = min(0.8, sweep/6)
                    var arc = Path()
                    arc.addArc(center:centre, radius:radius,
                               startAngle:.degrees(start + inset - 90),
                               endAngle:.degrees(start + sweep - inset - 90), clockwise:false)
                    let color = index == 0 ? theme.primary : index == 2 ? theme.primary.opacity(0.63) : Color.white.opacity(0.4)
                    context.stroke(arc, with:.color(color), lineWidth:9)
                    start += sweep
                }
                guard showMotion else { return }
                let angle = progress * 2 * Double.pi
                let x = centre.x + radius * CGFloat(sin(angle))
                let y = centre.y - radius * CGFloat(cos(angle))
                let marker = Path(ellipseIn:CGRect(x:x-7, y:y-7, width:14, height:14))
                context.fill(marker, with:.color(.white))
                context.stroke(marker, with:.color(theme.pacer), lineWidth:2)
            }.accessibilityHidden(true)
            VStack(spacing:4) {
                Text(phase).font(.system(size:phaseSize,weight:.semibold)).lineLimit(2)
                    .multilineTextAlignment(.center).minimumScaleFactor(0.75)
                RemainingTime(label:timeLabel,seconds:secondsLeft)
            }.padding(.horizontal,26)
        }
        .aspectRatio(1, contentMode:.fit)
        .frame(maxWidth:250)
        .frame(maxWidth:.infinity)
    }
}

