import SwiftUI

@main struct ResonanceApp: App {
    init() {
        if let savedTheme = UserDefaults.standard.string(forKey: "practiceTheme"),
           PracticeTheme(rawValue: savedTheme) == nil {
            UserDefaults.standard.set(PracticeTheme.tide.rawValue, forKey: "practiceTheme")
        }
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
    @State private var overnight = false
    @AppStorage("practicePace") private var savedPace = Data()
    @AppStorage("useSavedPace") private var calibrated = false
    @AppStorage("practiceInhalePercent") private var storedSplit = 40
    @State private var trialSplit = 40
    @State private var rechecking = false
    @State private var calibrating = false
    @State private var review: CalibrationReview?
    @State private var reviewFailed = false
    @State private var showResults = false
    @State private var showPaces = false
    @FocusState private var editing: String?
    @State private var drafts: [String:String] = [:]
    @State private var invalidFields: Set<String> = []

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing:16) {
                        masthead.id("top")
                        pacer
                        if calibrating && !session.previousRates.isEmpty { comfort }
                        if !session.active {
                            if !calibrating && !session.files.isEmpty && (!calibrated || usingPace) {
                                Button(showResults ? "Hide calibration results" : "View calibration results") {
                                    showResults.toggle()
                                }.frame(minHeight:44).disabled(!invalidFields.isEmpty)
                            }
                            if calibrating || showResults { calibrationResults.id("results") }
                        }
                        settings
                        if !session.active {
                            NavigationLink("Audio credits") { AudioCreditsView() }
                                .font(.footnote).frame(minHeight:44)
                        }
                    }
                    .frame(maxWidth:580)
                    .padding(16)
                    .frame(maxWidth:.infinity)
                    .foregroundStyle(theme.ink)
                }
                .scrollDismissesKeyboard(.interactively)
                .background(theme.page)
                .onChange(of:session.active) { _,_ in proxy.scrollTo("top",anchor:.top) }
                .onChange(of:showResults) { _, visible in
                    proxy.scrollTo(visible ? "results" : "top",anchor:.top)
                }
                .onChange(of:calibrating) { _,_ in proxy.scrollTo("top",anchor:.top) }
            }
            .toolbar(.hidden,for:.navigationBar)
            .toolbar {
                ToolbarItemGroup(placement:.keyboard) {
                    Spacer()
                    Button("Done") { editing = nil }
                }
            }
            .onChange(of:calibrated) { _,_ in showResults = false }
            .sheet(isPresented:$overnight) { NightView() }
        }
        .tint(theme.accent)
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .onChange(of:calibrating) { _,_ in
            if !calibrating { rechecking = false }
            showResults=false
            session.title="Ready"
            session.error=""
        }
        .onChange(of:session.active) { _,active in
            if active {focus = .pause} else if session.isPreview {focus = .preview}
        }
    }
    private var masthead: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
        return layout {
            HStack(spacing:10) {
                Image(systemName:"circle.circle.fill").accessibilityHidden(true)
                Text("Resonance").tracking(-0.7)
            }.font(.title2.weight(.medium)).accessibilityAddTraits(.isHeader)
            Spacer(minLength:0)
            HStack(spacing:6) {
                if !typeSize.isAccessibilitySize { Text("Theme").font(.caption) }
                Picker("Theme",selection:$theme) {
                    ForEach(PracticeTheme.allCases,id:\.self) { choice in Text(choice.name).tag(choice) }
                }.labelsHidden().fixedSize().fieldStyle(theme).fixedSize()
            }
        }
    }

    private var pacer: some View {
        VStack(spacing:12) {
            if session.active { activePacer } else { preparation }
            if !session.error.isEmpty {
                Label(session.error, systemImage:"exclamationmark.triangle").font(.callout)
            }
            if !calibrating && !session.isPreview && showPracticeTrace {
                PracticeTraceView(trace:session.practiceTrace,theme:theme,paused:session.paused,
                                  active:session.active,remaining:session.stageSecondsLeft)
            }
            if !session.active { breathingHelp }
        }
        .padding(.horizontal,20)
        .padding(.top,session.active ? 18 : 26)
        .padding(.bottom,session.active ? 22 : 12)
        .frame(maxWidth:.infinity)
        .foregroundStyle(.white)
        .tint(theme.primary)
        .background(theme.pacer,in:RoundedRectangle(cornerRadius:22))
    }

    private var settings: some View {
        VStack(alignment:.leading,spacing:14) {
            if !session.active {
                Text("Sound").panelHeading()
                controlLayout {
                    VStack(alignment:.leading) {
                        Text("Guidance tone")
                        Picker("Guidance tone",selection:$tone) {
                            Text("Soft bells").tag("bells"); Text("Shore wash").tag("shorewash"); Text("Warm keys").tag("keys")
                            Text("Rainstick").tag("rainstick")
                        }.labelsHidden().fieldStyle(theme)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    VStack(alignment:.leading) {
                        Text("Background loop")
                        Picker("Background loop",selection:$background) {
                            Text("Babbling stream").tag("stream"); Text("Ocean waves").tag("ocean")
                            Text("Soft rain").tag("rain")
                            Text("Rainforest birds & insects").tag("forest"); Text("None").tag("off")
                        }.labelsHidden().fieldStyle(theme)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
                controlLayout {
                    Text("Background volume").fixedSize(horizontal:!typeSize.isAccessibilitySize,vertical:true)
                    Slider(value:Binding(get:{backgroundLevel},set:{backgroundLevel = ($0*20).rounded()/20}),in:0...1) {Text("Background volume")}
                        .disabled(background == "off")
                }
                Toggle("Play a sound when practice ends",isOn:$completionChime)
                Toggle("Haptic cues while unlocked",isOn:$haptics)
                Divider()
            }
            if !calibrating || session.active {
                Text(session.active ? "Polar H9 / H10" : "Find your resonance breathing pace").panelHeading()
                if !session.hasLiveIntervals && !session.active {
                    Text("Your heart rate naturally rises and falls as you breathe. Connect a Polar H9 or H10 and try a few guided rhythms. Resonance uses the timing of your heartbeats to help you find a comfortable pace.")
                        .font(.callout).lineSpacing(3)
                }
                Text(session.signal).monospacedDigit()
                if !session.hasLiveIntervals && !session.strap.isConnectingOrConnected {
                    Button(calibrating ? "Reconnect strap" : "Connect strap") {session.strap.connect()}
                        .buttonStyle(.bordered).controlSize(.large)
                }
                if !calibrating && (session.hasLiveIntervals || !session.practiceTrace.points.isEmpty) {
                    Toggle("Show heart chart",isOn:$showPracticeTrace)
                }
            }
            if !session.active {
                if !calibrating && !usingPace {
                    Divider()
                    Text("Breathing pattern").panelHeading()
                    controlLayout {
                        duration("Inhale · seconds", $inhale, 0.5...15)
                        duration("Exhale · seconds", $exhale, 0.5...15)
                    }
                    controlLayout {
                        duration("Hold after inhale", $holdIn, 0...10)
                        duration("Hold after exhale", $holdOut, 0...10)
                    }
                    Divider()
                }
                Button("Overnight experiment") { overnight = true }.frame(minHeight:44)
            }
        }
        .font(.subheadline)
        .panel(theme)
    }

    private var controlLayout: AnyLayout {
        typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:12))
            : AnyLayout(HStackLayout(alignment:.center,spacing:12))
    }

    private var comfort: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Comfort · optional").panelHeading()
            ForEach(session.previousRates,id:\.self) { key in
                LabeledContent("\(key) breaths/min") {
                    Picker("Comfort at \(key) breaths/min",selection:Binding(
                        get:{session.ratings[key] ?? 0},
                        set:{session.ratings[key]=$0; session.save()}
                    )) {
                        Text("Unrated").tag(0)
                        ForEach(1...5,id:\.self) {Text("\($0)"+($0==1 ? " · uncomfortable" : $0==5 ? " · easy" : "")).tag($0)}
                    }.labelsHidden()
                }
            }
        }.panel(theme)
    }

    private var pace: PracticePace? { try? JSONDecoder().decode(PracticePace.self,from:savedPace) }
    private var practiceSplit: Int {
        get { pace?.bounded(storedSplit) ?? 50 }
        nonmutating set { storedSplit = pace?.bounded(newValue) ?? 50 }
    }
    private var usingPace: Bool { calibrated && pace != nil }
    private var practicePattern: [Double] {
        if usingPace, let pace { return pace.pattern(practiceSplit) }
        return [inhale,holdIn,exhale,holdOut]
    }

    private func savePace(_ rate: Double, split: Int? = nil) {
        guard rate > 0, let review,
              let data = try? JSONEncoder().encode(PracticePace(rate:rate,tested:review.split)) else { return }
        savedPace = data
        storedSplit = PracticePace(rate:rate,tested:review.split).bounded(split ?? review.split ?? 50)
        calibrated = true
        showResults = false
        calibrating = false
    }

    private func ratio(_ pct: Int) -> String { "\(pct):\(100-pct)" }

    private func calibrationDetails(_ pace: PracticePace) -> some View {
        DisclosureGroup("Calibration details") {
            if let review, review.recheckRate == nil {
                if review.split == pace.knownSplit { Text(source(pace.rate,review:review)) }
                if let pick = review.rate ?? review.repeatedLeader, pick != pace.rate || review.split != pace.knownSplit {
                    Text("\(review.rate == nil ? "Provisional leader" : "Calibration pick") · \(pick.formatted()) breaths/min")
                }
            }
            if let tested = pace.knownSplit {
                Text("Tested \(ratio(tested)) · The shaded band is a visual guide only.")
                if practiceSplit != tested {
                    Button("Reset to tested split") { practiceSplit = tested }.frame(minHeight:44)
                }
            } else {
                Text("Original split unknown. The dial uses 50:50 as its centre.")
            }
            if pace.limits.contains(50), practiceSplit != 50, pace.knownSplit != 50 {
                Button("Equal breaths · 50:50") { practiceSplit = 50 }.frame(minHeight:44)
            }
            if pace.offersRecheck(practiceSplit) {
                Button("Recheck pace with this split") {
                    trialSplit = practiceSplit
                    rechecking = true
                    calibrating = true
                }.frame(minHeight:44)
            }
            if let review, review.recheckRate == nil, review.split == pace.knownSplit,
               review.choices.count > 1, review.choices.contains(pace.rate) {
                Button(showPaces ? "Hide other paces" : "Change practice pace") { showPaces.toggle() }
                    .frame(minHeight:44).accessibilityIdentifier("changePace")
                if showPaces { paceOptions(review) }
            }
        }
    }

    private func stepSplit(_ delta: Int, pace: PracticePace) -> some View {
        Button {
            practiceSplit += delta
        } label: {
            Image(systemName:delta < 0 ? "minus" : "plus")
                .font(.system(size:20,weight:.bold)).frame(width:44,height:44)
                .background(theme.secondary,in:Circle())
        }
        .buttonStyle(.plain)
        .disabled(!pace.limits.contains(practiceSplit + delta))
        .accessibilityLabel(delta < 0 ? "Decrease inhale by one point" : "Increase inhale by one point")
    }

    private func source(_ rate: Double, review: CalibrationReview) -> String {
        if review.rate == rate { return "Calibration pick" }
        if review.repeatedLeader == rate { return "Provisional · Strongest heart-rate swing both days" }
        if review.initialRate == rate { return "Provisional · No clear calibration winner" }
        return "Practice preference"
    }

    private func paceOptions(_ review: CalibrationReview) -> some View {
        VStack(alignment:.leading,spacing:6) {
            ForEach(review.choices,id:\.self) { rate in
                let selected = pace?.rate == rate && pace?.tested == review.split
                Button {
                    savePace(rate,split:pace?.tested == review.split ? practiceSplit : nil)
                } label: {
                    HStack {
                        Image(systemName:selected ? "checkmark.circle.fill" : "circle")
                        VStack(alignment:.leading) {
                            Text("\(rate.formatted()) breaths/min")
                            if rate == review.rate || rate == review.initialRate || rate == review.repeatedLeader {
                                Text(source(rate,review:review)).font(.caption)
                            }
                        }
                        Spacer()
                        if selected { Text("In use").font(.caption.bold()) }
                    }.frame(minHeight:44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("practiceRate-\(rate)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var practiceMode: some View {
        Picker("Practice mode",selection:$calibrated) {
            Text("Manual").tag(false)
            Text("Calibrated").tag(true)
        }.pickerStyle(.segmented).disabled(!invalidFields.isEmpty).environment(\.colorScheme,.dark)
        if calibrated {
            if let pace {
                if typeSize.isAccessibilitySize {
                    VStack(spacing:4) {
                        Label(pace.rate.formatted(),systemImage:"lock.fill").font(.headline)
                        Text("breaths/min").font(.caption)
                    }.accessibilityElement(children:.ignore)
                        .accessibilityLabel("Locked · \(pace.rate.formatted()) breaths/min")
                        .accessibilityAddTraits(.isHeader)
                    VStack(spacing:4) {
                        Text("\(practicePattern[0],specifier:"%.1f") s in")
                        Text("\(practicePattern[2],specifier:"%.1f") s out")
                    }.font(.body.bold()).monospacedDigit()
                } else {
                    Label("Locked · \(pace.rate.formatted()) breaths/min",systemImage:"lock.fill")
                        .font(.headline).accessibilityAddTraits(.isHeader)
                    Text(patternSummary).font(.title3.bold()).monospacedDigit()
                        .multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
                }
                ZStack {
                    SplitDial(percent:Binding(get:{practiceSplit},set:{practiceSplit = $0}),
                              tested:pace.knownSplit,theme:theme,limits:pace.limits)
                    HStack {
                        stepSplit(-1,pace:pace)
                        Spacer()
                        stepSplit(1,pace:pace)
                    }.frame(maxWidth:330)
                }
                if pace.knownSplit == nil {
                    Text("Original split unknown").font(.subheadline)
                } else if pace.offersRecheck(practiceSplit) {
                    Text("Same pace, different split").font(.subheadline)
                } else if let review, review.split == pace.knownSplit, review.rate == nil,
                          review.initialRate == pace.rate {
                    Text("Provisional pace").font(.subheadline)
                }
            } else if reviewFailed {
                Text("Could not read your saved calibrations.")
            } else if let review {
                if review.recheckRate != nil {
                    Text("Review your recheck below before using it.")
                    paceOptions(review)
                } else {
                    Text("No eligible pace yet. Connect your strap to calibrate or choose Manual.")
                }
            } else {
                ProgressView("Checking saved sessions")
            }
        }
    }

    @ViewBuilder private var calibrationSetup: some View {
        if rechecking, let pace {
            Text("Recheck · " + ratio(trialSplit)).font(.headline)
            Text(pace.neighbors.map { $0.formatted() }.joined(separator:", ") + " breaths/min · 13 min")
            Text("Your saved pace stays in place until you choose a result.")
            Text("The split describes the breathing cue. The strap measures heartbeats, not breathing.").font(.caption)
            Button("Switch to full calibration") { rechecking = false }.frame(minHeight:44)
        } else {
            SplitDial(percent:$trialSplit,tested:nil,theme:theme,limits:nil)
            Button("Longer exhale · 40:60") { trialSplit = 40 }.frame(minHeight:44)
            Text("21 minutes · Five rates with the same split. Comfort ratings are optional. Repeat on another day with the same split to compare.")
                .font(.callout).multilineTextAlignment(.center).foregroundStyle(theme.pacerMuted)
        }
    }

    private var calibrationResults: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Find your practice pace").panelHeading()
            if let review {
                if !review.days.isEmpty {
                    Text(review.days.reversed().joined(separator:" · ")).font(.subheadline)
                    Text(review.split.map { "Tested split · " + ratio($0) } ?? "Tested split unknown")
                    if let original = review.recheckRate {
                        Text("Recheck of \(original.formatted()) breaths/min").bold()
                        ForEach(review.details,id:\.self) { Text($0).font(.subheadline) }
                    }
                    Text(review.summary).font(.headline)
                    Text("Comfort is optional. Ratings of 1 or 2 exclude that pace. Unrated trials count.")
                        .font(.subheadline)
                    if !review.choices.isEmpty {
                        if review.recheckRate != nil {
                            Text("Select a result to replace your saved pace.")
                        }
                        paceOptions(review)
                    }
                    if review.recheckRate == nil {
                        DisclosureGroup("Trial details") {
                            ForEach(review.details,id:\.self) { line in
                                Text(line).font(.subheadline).padding(.vertical,4)
                            }
                        }
                    }
                } else {
                    Text("Your first completed calibration will appear here.")
                }
                if calibrating && !rechecking && review.split == trialSplit && !review.repeatRates.isEmpty {
                    Text("Repeat in reverse order · " + review.repeatRates.map { $0.formatted() }.joined(separator:", ") + " breaths/min")
                        .font(.subheadline)
                    Button("Repeat promising rates") { start(true,rates:review.repeatRates) }
                        .buttonStyle(.bordered).disabled(!session.hasLiveIntervals)
                }
            } else if reviewFailed {
                Text("Could not read your saved calibrations.")
            } else {
                ProgressView("Checking saved sessions")
            }
        }.panel(theme)
        .task(id:session.ratings) { await loadReview() }
    }

    private func loadReview() async {
        review = nil
        reviewFailed = false
        do {
            let result = try await CalibrationReview.load(files:session.files)
            try Task.checkCancellation()
            review = result
        } catch {
            if !Task.isCancelled { reviewFailed = true }
        }
    }

    @ViewBuilder private var preparation: some View {
        if session.hasLiveIntervals || calibrating {
            Picker("Session mode",selection:$calibrating) {
                Text("Practice").tag(false)
                Text("Calibration").tag(true)
            }.disabled(!invalidFields.isEmpty).pickerStyle(.segmented).environment(\.colorScheme, .dark)
        }
        if calibrating || !calibrated {
            BreathDial(pattern:[], progress:0, phase:session.title,
                   secondsLeft:nil, timeLabel:"", showMotion:false, theme:theme)
            .accessibilityAddTraits(.isHeader)
        }
        if calibrating {
            calibrationSetup
            Text(session.signal).font(.headline).monospacedDigit()
            Text(session.hasLiveIntervals ? "Beat intervals received. Ready to calibrate." : "Waiting for beat intervals from your strap.")
                .font(.subheadline).multilineTextAlignment(.center)
            if !session.strap.isConnectingOrConnected && !session.hasLiveIntervals {
                Button("Reconnect strap") { session.strap.connect() }
                    .buttonStyle(PacerButtonStyle(theme:theme,primary:false))
            }
            Button("Use Practice without a strap") { calibrating = false }
                .buttonStyle(.borderless).frame(minHeight:44)
        } else {
            VStack(spacing:10) { practiceMode }
                .task(id:calibrated) {
                    guard calibrated, !showResults else { return }
                    await loadReview()
                    guard !Task.isCancelled, calibrated, pace == nil,
                          let rate = review?.initialRate else { return }
                    savePace(rate)
                }
            VStack(spacing:6) {
                if calibrated { EmptyView() }
                else if invalidFields.isEmpty {
                    Text(patternSummary).font(.headline).monospacedDigit()
                } else {
                    Text("Check the times in Breathing pattern.").font(.headline)
                }
                if !calibrated { Text(guidanceDescription).font(.callout).foregroundStyle(theme.pacerMuted) }
            }.multilineTextAlignment(.center)
            VStack(spacing:2) {
                HStack {
                    Text("Session duration")
                    Spacer()
                    Text("\(minutes) min").monospacedDigit().bold()
                }
                Slider(value:Binding(get:{Double(minutes)},set:{minutes=Int($0.rounded())}),in:1...60) {
                    Text("Session duration")
                }.accessibilityValue(Text("\(minutes) minutes"))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: minutes = min(60, minutes + 1)
                    case .decrement: minutes = max(1, minutes - 1)
                    @unknown default: break
                    }
                }
            }
        }
        ViewThatFits(in:.horizontal) {
            HStack(spacing:10) { startButtons }.fixedSize(horizontal:true,vertical:false)
            VStack(spacing:10) { startButtons }
        }
    }

    @ViewBuilder private var startButtons: some View {
        Button(calibrating ? (rechecking ? "Start recheck" : "Start calibration") : "Start practice") {start(calibrating)}
            .buttonStyle(PacerButtonStyle(theme:theme))
            .disabled(calibrating ? !session.hasLiveIntervals : !invalidFields.isEmpty || (calibrated && pace == nil))
        Button("Preview one breath") {start(false,preview:true)}
            .buttonStyle(PacerButtonStyle(theme:theme,primary:false))
            .disabled(!invalidFields.isEmpty || (!calibrating && calibrated && pace == nil))
            .accessibilityFocused($focus,equals:.preview)
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder private var activePacer: some View {
        if session.isPreview {
            Text("One-breath preview").font(.headline)
            Text(guidanceDescription).font(.callout).foregroundStyle(theme.pacerMuted).multilineTextAlignment(.center)
        } else if calibrating {
            Text(session.title).font(.headline).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
        }
        if !calibrating && usingPace, let pace {
            Text("Locked · \(pace.rate.formatted()) breaths/min · " + patternSummary).monospacedDigit()
        }
        let pattern = session.current["pattern"] as? [Double] ?? []
        let duration = pattern.reduce(0, +)
        TimelineView(.animation(paused: session.paused || reduceMotion || duration <= 0)) { _ in
            let elapsed = session.pacerElapsed()
            let progress = session.practiceTiming?.progress(at:elapsed)
                ?? (duration > 0 ? elapsed.truncatingRemainder(dividingBy: duration) / duration : 0)
            BreathDial(pattern: pattern, progress: progress, phase: session.paused ? "Paused" : session.phase,
                       secondsLeft: session.stageSecondsLeft, timeLabel: session.timeLabel,
                       showMotion: !reduceMotion, theme: theme)
        }
        let controls = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing:10)) : AnyLayout(HStackLayout(spacing:10))
        controls {
            Button(session.paused ? "Resume" : "Pause") {session.pauseResume()}
                .buttonStyle(PacerButtonStyle(theme:theme)).accessibilityFocused($focus,equals:.pause)
            Button(session.isPreview ? "Stop preview" : "Stop", role:.destructive) {session.advance("stopped",stop:true)}
                .buttonStyle(PacerButtonStyle(theme:theme,primary:false))
        }
        if session.rateKey != nil {
            Button("Skip this rate") {session.advance("skipped")}
                .buttonStyle(PacerButtonStyle(theme:theme,primary:false))
        }
    }

    private var breathingHelp: some View {
        VStack(spacing:0) {
            if !calibrating && calibrated, let pace { calibrationDetails(pace) }
            DisclosureGroup("How to breathe") {
                if !calibrating && calibrated { Text(guidanceDescription) }
                Text("Sit comfortably or lie down. Try one breath with the sound on, then close your eyes if you like.")
                Text("As the inhale cue begins, breathe in gently through your nose. At the exhale cue, breathe out slowly through lightly pursed lips, as though you’re making a candle flame flicker. Keep each breath easy. If following the cue feels like a stretch, return to your usual breathing.")
            }
            DisclosureGroup("What is resonance breathing?") {
                Text("Your heart usually speeds up a little as you breathe in and slows as you breathe out. At a particular slow pace, that rhythm can line up with the reflex that keeps blood pressure steady. The rise and fall in heart rate becomes more pronounced. This is called resonance.")
                Text("For many people that pace is near six breaths a minute. Five seconds in and five seconds out is one example. Calibration helps you find a pace that feels comfortable and produces a repeatable response on your chest strap.")
                Text("Why practise? Slow breathing may help you feel calmer. Across studies of breathing exercises, people reported modest reductions in stress on average. The clearest immediate effect of resonance breathing is a stronger heart-rate rhythm during practice. How relaxed you feel can vary from day to day.")
                Link("How resonance works", destination: URL(string: "https://pmc.ncbi.nlm.nih.gov/articles/PMC7578229/")!)
                Link("Research on breathing and stress", destination: URL(string: "https://pubmed.ncbi.nlm.nih.gov/36624160/")!)
            }
        }
        .disclosureGroupStyle(BreathingHelpStyle())
        .font(.subheadline)
        .foregroundStyle(theme.pacerMuted)
        .buttonStyle(.borderless)
    }

    private var patternSummary: String {
        let parts = zip(["in","hold","out","hold"],practicePattern)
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
        editing = nil
        session.haptics=haptics
        session.completionChime=completionChime
        session.tone=tone;session.background=background;session.backgroundLevel=backgroundLevel
        let selected = rechecking ? pace?.neighbors : rates
        let previewRate = rechecking ? pace?.rate ?? 6 : 6.5
        let pattern = calibrating && preview
            ? PracticePace(rate:previewRate,tested:trialSplit).pattern(trialSplit) : practicePattern
        session.start(calibration:calibration,pattern:pattern,minutes:minutes,rates:selected,preview:preview,inhalePercent:trialSplit,
                      recheck:rechecking ? pace?.rate : nil)
    }
    private func duration(_ name:String,_ value:Binding<Double>,_ range:ClosedRange<Double>) -> some View {
        VStack(alignment:.leading) {
            Text(name)
            TextField(name,text:Binding(get:{
                drafts[name] ?? value.wrappedValue.formatted(.number.precision(.fractionLength(0...1)))
            },set:{ text in
                drafts[name] = text
                let decimal = text.replacingOccurrences(of:",",with:".")
                guard let seconds = Double(decimal), range.contains(seconds),
                      seconds == (seconds*10).rounded()/10 else {
                    invalidFields.insert(name)
                    return
                }
                invalidFields.remove(name)
                value.wrappedValue = seconds
            }))
            .keyboardType(.decimalPad)
            .focused($editing,equals:name)
            .padding(.horizontal,12)
            .fieldStyle(theme)
            .onChange(of:editing) { _,field in
                if field != name && !invalidFields.contains(name) { drafts[name] = nil }
            }
            if invalidFields.contains(name) {
                Text("Enter \(range.lowerBound.formatted())–\(range.upperBound.formatted()) s in tenths.")
                    .font(.caption).foregroundStyle(.red)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

private extension View {
    func panel(_ theme:PracticeTheme) -> some View {
        self.padding(19)
            .frame(maxWidth:.infinity,alignment:.leading)
            .background(theme.surface,in:RoundedRectangle(cornerRadius:21))
            .overlay { RoundedRectangle(cornerRadius:21).strokeBorder(theme.line) }
    }

    func fieldStyle(_ theme:PracticeTheme) -> some View {
        self.frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
            .background(theme.surface,in:RoundedRectangle(cornerRadius:10))
            .overlay { RoundedRectangle(cornerRadius:10).strokeBorder(theme.ink.opacity(0.55)) }
    }

    func panelHeading() -> some View {
        self.font(.title3.weight(.medium)).accessibilityAddTraits(.isHeader)
    }
}

private struct BreathingHelpStyle: DisclosureGroupStyle {
    func makeBody(configuration:Configuration) -> some View {
        VStack(spacing:0) {
            Button {
                configuration.isExpanded.toggle()
            } label: {
                HStack(spacing:6) {
                    Image(systemName:configuration.isExpanded ? "arrowtriangle.down.fill" : "arrowtriangle.right.fill")
                        .font(.caption2).accessibilityHidden(true)
                    configuration.label.underline()
                }.frame(minHeight:44)
            }
            .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
            if configuration.isExpanded {
                VStack(alignment:.leading,spacing:12) { configuration.content }
                    .lineSpacing(3).padding(.vertical,8)
            }
        }
    }
}

private struct RemainingTime: View {
    let label: String
    let seconds: Int
    var body: some View {
        VStack(spacing:1) {
            Text(String(format:"%d:%02d",seconds/60,seconds%60)).monospacedDigit()
            Text(label).font(.caption)
        }.accessibilityElement(children:.ignore)
         .accessibilityLabel(Text(label)).accessibilityValue(Text("\(seconds) seconds"))
    }
}

private struct BreathDial: View {
    let pattern: [Double]
    let progress: Double
    let phase: String
    let secondsLeft: Int?
    let timeLabel: String
    let showMotion: Bool
    let theme: PracticeTheme
    private var expansion: CGFloat {
        guard showMotion, pattern.count == 4 else { return 0.78 }
        let elapsed = progress * pattern.reduce(0,+)
        let exhaleStart = pattern[0] + pattern[1]
        let fraction = elapsed < exhaleStart
            ? elapsed / max(0.5,pattern[0])
            : 1 - (elapsed - exhaleStart) / max(0.5,pattern[2])
        return 0.65 + 0.35 * min(1,max(0,fraction))
    }
    @ScaledMetric(relativeTo:.largeTitle) var phaseSize: CGFloat = 38
    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors:[theme.orb,theme.pacer], center:.topLeading,
                                     startRadius:8, endRadius:180))
                .overlay { Circle().strokeBorder(theme.orb,lineWidth:1) }
                .padding(pattern.isEmpty ? 12 : 44)
                .scaleEffect(expansion)
                .accessibilityHidden(true)
            BreathRing(pattern: pattern, theme: theme)
                .accessibilityHidden(true)
            if showMotion && !pattern.isEmpty {
                GeometryReader { geometry in
                    let radius = min(geometry.size.width, geometry.size.height) / 2 - 9
                    Circle()
                        .fill(.white)
                        .overlay { Circle().stroke(theme.pacer, lineWidth: 2) }
                        .frame(width: 14, height: 14)
                        .offset(y: -radius)
                        .rotationEffect(.degrees(progress * 360))
                        .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                }
                .accessibilityHidden(true)
            }
            VStack(spacing:4) {
                Text(phase).font(.system(size:min(phaseSize,52),weight:.semibold)).lineLimit(2)
                    .multilineTextAlignment(.center).minimumScaleFactor(0.48)
                if let secondsLeft { RemainingTime(label:timeLabel,seconds:secondsLeft).foregroundStyle(theme.pacerMuted) }
            }.padding(.horizontal,pattern.isEmpty ? 20 : 54)
        }
        .aspectRatio(1, contentMode:.fit)
        .frame(maxWidth:secondsLeft == nil ? 280 : 320)
        .frame(maxWidth:.infinity)
    }
}


private struct BreathRing: View {
    let pattern: [Double]
    let theme: PracticeTheme

    var body: some View {
        Canvas { context, size in
            let centre = CGPoint(x:size.width/2, y:size.height/2)
            let radius = min(size.width,size.height)/2 - 9
            let total = pattern.reduce(0,+)
            guard radius > 0 else { return }
            if total == 0 {
                let outline = CGRect(x:centre.x-radius, y:centre.y-radius, width:2*radius, height:2*radius)
                context.stroke(Path(ellipseIn:outline), with:.color(theme.pacerMuted.opacity(0.45)), lineWidth:1)
                context.stroke(Path(ellipseIn:outline.insetBy(dx:10,dy:10)),
                               with:.color(theme.pacerMuted.opacity(0.35)), style:StrokeStyle(lineWidth:1,dash:[3,4]))
                return
            }
            var start = 0.0
            for (index, seconds) in pattern.enumerated() where seconds > 0 {
                let sweep = seconds/total * 360
                let inset = min(0.8, sweep/6)
                var arc = Path()
                arc.addArc(center:centre, radius:radius,
                           startAngle:.degrees(start + inset - 90),
                           endAngle:.degrees(start + sweep - inset - 90), clockwise:false)
                let color = index == 0 ? theme.inhale : index == 2 ? theme.exhale : theme.hold
                context.stroke(arc, with:.color(color), lineWidth:8)
                let name = ["Inhale","Hold in","Exhale","Hold out"][index]
                let label = context.resolve(Text(name).font(.caption.weight(.semibold)).foregroundColor(theme.pacerMuted))
                let labelSize = label.measure(in:size)
                let track = radius - 18
                if labelSize.height <= 22 && labelSize.width + 12 < sweep * .pi / 180 * track {
                    var layer = context
                    let mid = start + sweep / 2
                    layer.translateBy(x:centre.x,y:centre.y)
                    layer.rotate(by:.degrees(mid))
                    layer.translateBy(x:0,y:-track)
                    if mid > 90 && mid <= 270 { layer.rotate(by:.degrees(180)) }
                    layer.draw(label,at:.zero)
                }
                start += sweep
            }
        }
    }
}


private struct SplitDial: View {
    @Binding var percent: Int
    let tested: Int?
    let theme: PracticeTheme

    let limits: ClosedRange<Int>?
    private var bounds: ClosedRange<Int> { limits ?? PracticePace.range }
    private var fraction: CGFloat { CGFloat(percent) / 100 }

    var body: some View {
        VStack(spacing:0) {
            // Both arcs start at six o'clock. Equal phases meet at twelve.
            ZStack {
                Circle().trim(from:0,to:fraction)
                    .stroke(theme.inhale,lineWidth:14).rotationEffect(.degrees(90))
                Circle().trim(from:fraction,to:1)
                    .stroke(theme.hold,lineWidth:14).rotationEffect(.degrees(90))
                Rectangle().fill(theme.pacer).frame(width:4,height:16).offset(y:82)
                if let tested {
                    let middle = CGFloat(tested)/100
                    let width = CGFloat(PracticePace.guide)/100
                    Circle().trim(from:middle-width,to:middle+width)
                        .stroke(.white.opacity(0.45),style:StrokeStyle(lineWidth:4,lineCap:.round))
                        .frame(width:122,height:122).rotationEffect(.degrees(90))
                    Rectangle().frame(width:2,height:12).offset(y:61)
                        .rotationEffect(.degrees(Double(tested)*3.6))
                }
                VStack(spacing:3) {
                    Text("Inhale   Exhale").font(.caption)
                    Text("\(percent):\(100-percent)").font(.title2.bold()).monospacedDigit()
                }.dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(width:118,height:88).minimumScaleFactor(0.6)
                Circle().fill(.white).frame(width:26,height:26)
                    .overlay(Circle().stroke(theme.pacer,lineWidth:3))
                    .offset(y:82).rotationEffect(.degrees(Double(percent)*3.6))
            }
            .frame(width:164,height:164).padding(22)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance:0).onChanged { drag in
                let x = drag.location.x - 104
                let y = drag.location.y - 104
                guard hypot(x,y) > 48, y < 0 else { return }
                let pct = 50 + Int((atan2(x,-y) * 50 / .pi).rounded())
                percent = min(bounds.upperBound,max(bounds.lowerBound,pct))
            })
            .accessibilityElement(children:.ignore)
            .accessibilityIdentifier("splitDial")
            .accessibilityLabel("Inhale and exhale ratio")
            .accessibilityValue("\(percent) percent in, \(100-percent) percent out")
            .accessibilityHint("Inhale from \(bounds.lowerBound) to \(bounds.upperBound) percent in one point steps.")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: percent = min(bounds.upperBound,percent+1)
                case .decrement: percent = max(bounds.lowerBound,percent-1)
                @unknown default: break
                }
            }
            if limits == nil {
                Text("Drag the dot · Equal breaths at the top").font(.caption)
                Button("Equal breaths · 50:50") { percent = 50 }.frame(minHeight:44)
            }
        }
    }
}
