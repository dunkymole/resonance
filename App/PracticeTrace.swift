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

    var body: some View {
        if !trace.points.isEmpty {
            VStack(alignment:.leading,spacing:12) {
                TraceLane(title:"Heart rate",unit:"bpm",points:trace.points,value:\.hr,segment:\.hrSegment,
                          duration:trace.duration,color:theme.primary,latest:trace.receiving ? trace.points.last?.hr : nil)
                TraceLane(title:"HRV · 30-second RMSSD",unit:"ms",points:trace.points,value:\.hrv,segment:\.hrvSegment,
                          duration:trace.duration,color:theme.secondaryTrace,latest:trace.displayHRV)
                if paused {Text("Paused").font(.caption)}
                else if !trace.receiving {Text("Waiting for fresh beats").font(.caption)}
                else if trace.hrvState == "waiting" {Text("Waiting for beat intervals from your strap.").font(.caption)}
                else if trace.hrvState == "warming" {Text("Collecting beat intervals for HRV · \(trace.progressSeconds) of 30 s").font(.caption).monospacedDigit()}
                else if trace.hrvState == "quality" {Text("Waiting for clearer beat intervals. Check strap contact.").font(.caption)}
            }.padding(.vertical,6)
        }
    }
}

private struct TraceLane: View {
    let title: String, unit: String
    let points: [TracePoint]
    let value: KeyPath<TracePoint,Double?>
    let segment: KeyPath<TracePoint,Int>
    let duration: Double
    let color: Color
    let latest: Double?

    var body: some View {
        let values=points.compactMap { $0[keyPath:value] }
        let low=max(0,floor((values.min() ?? 0)/10)*10)
        let high=max(low+10,ceil((values.max() ?? 10)/10)*10)
        VStack(alignment:.leading,spacing:5) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                Text(latest.map {"\(Int($0.rounded())) \(unit)"} ?? "— \(unit)").monospacedDigit()
            }
            HStack(spacing:6) {
                VStack(alignment:.trailing) {
                    Text("\(Int(high))"); Spacer(); Text("\(Int(low))")
                }.font(.caption2).monospacedDigit().foregroundStyle(.white.opacity(0.82))
                Canvas { context, size in
                    var grid=Path()
                    for y in [CGFloat(1),size.height/2,size.height-1] {
                        grid.move(to:CGPoint(x:0,y:y));grid.addLine(to:CGPoint(x:size.width,y:y))
                    }
                    context.stroke(grid,with:.color(.white.opacity(0.22)),lineWidth:1)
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
            HStack {Text("0 min");Spacer();Text("\(Int(duration/60)) min")}
                .font(.caption2).foregroundStyle(.white.opacity(0.82))
        }
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(title)
        .accessibilityValue(latest.map {"\(Int($0.rounded())) \(unit)"} ?? "Waiting for data")
    }
}
