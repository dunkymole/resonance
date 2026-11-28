import SwiftUI

@main struct ResonanceApp: App {
    init() {
        if UserDefaults.standard.string(forKey:"tone") == "flute" {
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
    @AppStorage("visual") private var visual = true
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
                Picker("Session mode",selection:$calibrating) {
                    Text("Practice").tag(false); Text("Calibration").tag(true)
                }.pickerStyle(.segmented).disabled(session.active)
                Section {
                    Text(session.title).font(.title2.bold())
                    if session.active {
                        if visual {Text(session.paused ? "Paused" : session.phase).font(.largeTitle)}
                        if visual, let pattern=session.current["pattern"] as? [Double] {
                            BreathTrack(pattern:pattern, progress:session.cycleProgress,theme:theme)
                            Text(session.nextCue).monospacedDigit()
                        }
                        Button(session.paused ? "Resume" : "Pause") {session.pauseResume()}
                        if session.rateKey != nil {Button("Skip this rate") {session.advance("skipped")}}
                        Button(session.isPreview ? "Stop preview" : "Stop and save", role:.destructive) {session.advance("stopped",stop:true)}
                    } else {
                        if !calibrating {
                            LabeledContent("Session duration", value:"\(minutes) min")
                            Slider(value:Binding(get:{Double(minutes)},set:{minutes=Int($0.rounded())}),in:1...60,step:1) {
                                Text("Session duration")
                            }.accessibilityValue(Text("\(minutes) minutes"))
                        }
                        Button(calibrating ? "Start calibration" : "Start practice") {start(calibrating)}
                        Text("Breathe in with the rising tone and out with the falling tone. Holds have a steady tone.")
                    }
                }
                .listRowBackground(theme.pacer)
                .foregroundStyle(.white)
                .tint(theme.primary)
                .buttonStyle(PacerButtonStyle(theme:theme))
                if session.active && !calibrating && !session.isPreview && showPracticeTrace {
                    PracticeTraceSection(trace:session.practiceTrace,theme:theme,paused:session.paused)
                }
                Section("Polar H10") {
                    Text(session.signal)
                    Button("Connect H10") {session.strap.connect()}
                    if !calibrating {Toggle("Show live heart chart",isOn:$showPracticeTrace)}
                }
                if !session.active {
                    Section("Sound") {
                        Picker("Guidance tone",selection:$tone) {
                            Text("Soft bells").tag("bells"); Text("Handpan").tag("handpan"); Text("Warm keys").tag("keys")
                        }
                        Picker("Background loop",selection:$background) {
                            Text("Babbling stream").tag("stream"); Text("Ocean waves").tag("ocean")
                            Text("Soft rain").tag("rain")
                            Text("Rainforest birds & insects").tag("forest"); Text("None").tag("off")
                        }
                        Slider(value:$backgroundLevel,in:0...1) {Text("Background volume")}
                        Button("Preview one breath") {start(false,preview:true)}
                        Link("Sound credits",destination:URL(string:"https://github.com/dunkymole/resonance/blob/main/SOUND-CREDITS.md")!)
                    }
                    Section(calibrating ? "Guidance" : "Daily pattern") {
                        if !calibrating {
                            duration("Inhale", $inhale, 0.5...15)
                            duration("Hold after inhale", $holdIn, 0...10)
                            duration("Exhale", $exhale, 0.5...15)
                            duration("Hold after exhale", $holdOut, 0...10)
                        }
                        Toggle("Visual cues",isOn:$visual)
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
                            Text("Estimate a comfortable training pace. The strap measures heartbeats. Actual breathing is unmeasured.")
                            Text("21 minutes · settle, breathe normally, then try five rates. Rate comfort during each rest or after the session.")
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
                            }
                            if let suggested {
                                Button("Save suggested daily pattern") {
                                    inhale=(300/suggested).rounded()/10;exhale=inhale;holdIn=0;holdOut=0;calibrating=false
                                }
                            }
                        }
                    }
                    if !session.files.isEmpty {
                        Section("History") {
                            ForEach(session.files,id:\.self) { url in
                                let parts=url.deletingPathExtension().lastPathComponent.split(separator:"-",maxSplits:2)
                                if parts.count>1, let seconds=Double(parts[1]) {
                                    Text(Date(timeIntervalSince1970:seconds),format:.dateTime.year().month().day().hour().minute())
                                }
                            }
                        }
                    }
                }
                if !session.error.isEmpty {Text(session.error).foregroundStyle(.red)}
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
    }
    private func start(_ calibration: Bool, rates: [Double]? = nil, preview: Bool = false) {
        comparison=""; suggested=nil; retest=[]
        session.haptics=haptics
        session.tone=tone;session.background=background;session.backgroundLevel=backgroundLevel
        session.start(calibration:calibration,pattern:[inhale,holdIn,exhale,holdOut],minutes:minutes,rates:rates,preview:preview)
    }
    private func duration(_ name:String,_ value:Binding<Double>,_ range:ClosedRange<Double>) -> some View {
        Stepper("\(name) · \(value.wrappedValue,specifier:"%.1f") s",value:value,in:range,step:0.1)
    }
}

struct BreathTrack: View {
    let pattern: [Double]
    let progress: Double
    let theme: PracticeTheme
    private let names=["Inhale","Hold","Exhale","Hold"]
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment:.leading) {
                HStack(spacing:0) {
                    ForEach(pattern.indices,id:\.self) { i in
                        if pattern[i]>0 {
                            Text(names[i]).font(.caption2).lineLimit(1)
                                .frame(width:geometry.size.width*pattern[i]/pattern.reduce(0,+),height:24)
                                .foregroundStyle(theme.primaryInk)
                                .background(i==0 ? theme.primary : i==2 ? Color.white : Color(white:0.78))
                                .clipped()
                        }
                    }
                }
                Rectangle().frame(width:3,height:32).offset(x:max(0,(geometry.size.width-3)*progress))
            }
        }.frame(height:32).accessibilityLabel("Breath cycle progress").accessibilityValue(Text("\(Int(progress*100)) percent"))
    }
}

