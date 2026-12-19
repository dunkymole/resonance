import SwiftUI
import JavaScriptCore

struct TracePoint {
    let time: Double
    let hr: Double?
    let hrv: Double?
    let hrSegment: Int
    let hrvSegment: Int
}

final class LivePracticeTrace: ObservableObject {
    @Published private(set) var points: [TracePoint] = []
    @Published private(set) var receiving = false
    @Published private(set) var displayHRV: Double?
    @Published private(set) var hrvState = "waiting"
    @Published private(set) var progressSeconds = 0
    private(set) var duration = 0.0
    private let core: Core
    private var model: JSValue?

    init(core: Core) {self.core=core}

    func reset(duration: Double) {
        self.duration=duration
        points.removeAll()
        receiving=false
        displayHRV=nil; hrvState="waiting"; progressSeconds=0
        model=duration > 0 ? core.call("createPracticeTrace",[]) : nil
    }

    func breakSeries(at time: Double) {
        guard let model else {return}
        _ = core.call("practiceTraceBreak",[model,time])
        receiving=false
        displayHRV=nil; hrvState="waiting"; progressSeconds=0
    }

    func receive(_ row: Row, at time: Double) {
        guard let model,
              let update=core.call("practiceTracePacket",[model,time,row])?.toDictionary(),
              let hrSegment=update["hrSegment"] as? NSNumber,
              let hrvSegment=update["hrvSegment"] as? NSNumber else {return}
        let point=TracePoint(time:time,hr:(update["hr"] as? NSNumber)?.doubleValue,
                             hrv:(update["hrv"] as? NSNumber)?.doubleValue,
                             hrSegment:hrSegment.intValue,hrvSegment:hrvSegment.intValue)
        displayHRV=(update["displayHrv"] as? NSNumber)?.doubleValue
        hrvState=update["hrvState"] as? String ?? "waiting"
        progressSeconds=(update["progressSeconds"] as? NSNumber)?.intValue ?? 0
        receiving=point.hr != nil || point.hrv != nil
        if receiving || !points.isEmpty {points.append(point)}
    }
}

struct PracticeTraceView: View {
    @ObservedObject var trace: LivePracticeTrace
    let theme: PracticeTheme
    let paused: Bool
    let active: Bool
    let remaining: Int
    @State private var expanded = true

    private var elapsed: Int { max(0, Int(ceil(trace.duration)) - remaining) }
    private func clock(_ seconds: Int) -> String {
        String(format:"%d:%02d",seconds/60,seconds%60)
    }
    private func reading(_ value: Double?) -> String {
        value.map { String(Int($0.rounded())) } ?? "—"
    }

    var body: some View {
        if !trace.points.isEmpty {
            DisclosureGroup(isExpanded:$expanded) {
                TraceLane(title:"Heart rate (bpm)",points:trace.points,value:\.hr,segment:\.hrSegment,
                          duration:trace.duration,elapsed:elapsed,color:theme.primary)
                TraceLane(title:"HRV (ms)",points:trace.points,value:\.hrv,segment:\.hrvSegment,
                          duration:trace.duration,elapsed:elapsed,color:theme.secondaryTrace)
                HStack {
                    Text("0:00")
                    Spacer()
                    Text(clock(Int(trace.duration/2)))
                    Spacer()
                    Text(clock(Int(trace.duration)))
                }.font(.caption).monospacedDigit().padding(.leading,36)
                if !active {Text("Session ended at \(clock(elapsed))").font(.caption)}
                else if paused {Text("Practice paused").font(.caption)}
                else if !trace.receiving {Text("Waiting for fresh beats").font(.caption)}
                else if trace.hrvState == "waiting" {Text("Waiting for beat intervals from your strap.").font(.caption)}
                else if trace.hrvState == "warming" {Text("Collecting beat intervals for HRV · \(trace.progressSeconds) of 30 s").font(.caption).monospacedDigit()}
                else if trace.hrvState == "quality" {Text("Waiting for clearer beat intervals. Check strap contact.").font(.caption)}
                Text("Elapsed practice time · HRV is 30-second RMSSD. Gaps indicate missing or unusable readings.")
                    .font(.caption).foregroundStyle(theme.pacerMuted)
            } label: {
                VStack(alignment:.leading,spacing:6) {
                    Text(active ? "Live readings" : "Practice readings").font(.headline)
                    ViewThatFits(in:.horizontal) {
                        HStack(spacing:14) { readings }.fixedSize()
                        VStack(alignment:.leading) { readings }
                    }.font(.subheadline).monospacedDigit()
                }
            }.buttonStyle(.borderless)
        }
    }

    @ViewBuilder private var readings: some View {
        Group {
            Text("Heart rate \(reading(trace.receiving ? trace.points.last?.hr : nil)) bpm").foregroundStyle(theme.primary)
            Text("HRV \(reading(trace.displayHRV)) ms").foregroundStyle(theme.secondaryTrace)
        }
    }
}

private struct TraceLane: View {
    let title: String
    let points: [TracePoint]
    let value: KeyPath<TracePoint,Double?>
    let segment: KeyPath<TracePoint,Int>
    let duration: Double
    let elapsed: Int
    let color: Color


    var body: some View {
        let values=points.compactMap { $0[keyPath:value] }
        let heart = value == \.hr
        let low = heart ? max(0,floor(((values.min() ?? 0)-2)/10)*10) : 0
        let high = values.max().map {max(low+10,ceil(($0+2)/10)*10)} ?? (heart ? 100 : 50)
        VStack(alignment:.leading,spacing:5) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(color)
            HStack(spacing:6) {
                VStack(alignment:.trailing) {
                    Text("\(Int(high))"); Spacer(); Text("\(Int(low))")
                }.frame(width:30,alignment:.trailing).font(.caption2).monospacedDigit().foregroundStyle(.white.opacity(0.82))
                Canvas { context, size in
                    var grid=Path()
                    for y in [CGFloat(1),size.height/2,size.height-1] {
                        grid.move(to:CGPoint(x:0,y:y));grid.addLine(to:CGPoint(x:size.width,y:y))
                    }
                    context.stroke(grid,with:.color(.white.opacity(0.22)),lineWidth:1)
                    let cursor = size.width * min(1,Double(elapsed)/max(1,duration))
                    var marker = Path()
                    marker.move(to:CGPoint(x:cursor,y:0))
                    marker.addLine(to:CGPoint(x:cursor,y:size.height))
                    context.stroke(marker,with:.color(.white.opacity(0.6)),style:StrokeStyle(lineWidth:1,dash:[3,3]))
                    var path=Path(), starts=Path(), previousSegment: Int?
                    for point in points {
                        guard let reading=point[keyPath:value] else {continue}
                        let x=CGFloat(min(1,max(0,point.time/max(1,duration))))*size.width
                        let y=1+CGFloat((high-reading)/(high-low))*(size.height-2)
                        let position=CGPoint(x:x,y:y)
                        if previousSegment==point[keyPath:segment] {path.addLine(to:position)}
                        else {
                            path.move(to:position)
                            starts.addEllipse(in:CGRect(x:x-1.5,y:y-1.5,width:3,height:3))
                        }
                        previousSegment=point[keyPath:segment]
                    }
                    context.stroke(path,with:.color(color),lineWidth:2)
                    context.fill(starts,with:.color(color))
                }.accessibilityHidden(true)
            }.frame(height:62)
        }.accessibilityHidden(true)
    }
}
