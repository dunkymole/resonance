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
    private(set) var duration = 0.0
    private let core: Core
    private var model: JSValue?

    init(core: Core) {self.core=core}

    func reset(duration: Double) {
        self.duration=duration
        points.removeAll()
        receiving=false
        model=duration > 0 ? core.call("createPracticeTrace",[]) : nil
    }

    func breakSeries(at time: Double) {
        guard let model else {return}
        _ = core.call("practiceTraceBreak",[model,time])
        receiving=false
    }

    func receive(_ row: Row, at time: Double) {
        guard let model,
              let update=core.call("practiceTracePacket",[model,time,row])?.toDictionary(),
              let hrSegment=update["hrSegment"] as? NSNumber,
              let hrvSegment=update["hrvSegment"] as? NSNumber else {return}
        let point=TracePoint(time:time,hr:(update["hr"] as? NSNumber)?.doubleValue,
                             hrv:(update["hrv"] as? NSNumber)?.doubleValue,
                             hrSegment:hrSegment.intValue,hrvSegment:hrvSegment.intValue)
        receiving=point.hr != nil || point.hrv != nil
        if receiving || !points.isEmpty {points.append(point)}
    }
}

struct PracticeTraceSection: View {
    @ObservedObject var trace: LivePracticeTrace
    let theme: PracticeTheme
    let paused: Bool

    var body: some View {
        if !trace.points.isEmpty {
            Section("Live heart chart") {
                TraceLane(title:"Heart rate",unit:"bpm",points:trace.points,value:\.hr,segment:\.hrSegment,
                          duration:trace.duration,color:theme.accent,receiving:trace.receiving)
                TraceLane(title:"HRV · 30-second RMSSD",unit:"ms",points:trace.points,value:\.hrv,segment:\.hrvSegment,
                          duration:trace.duration,color:theme.secondaryTrace,receiving:trace.receiving)
                if paused {Text("Paused").font(.caption)}
                else if !trace.receiving {Text("Waiting for fresh beats").font(.caption)}
                else if trace.points.last?.hrv == nil {Text("HRV needs 30 seconds of continuous, usable beat intervals.").font(.caption)}
            }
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
    let receiving: Bool

    var body: some View {
        let values=points.compactMap { $0[keyPath:value] }
        let low=max(0,floor((values.min() ?? 0)/10)*10)
        let high=max(low+10,ceil((values.max() ?? 10)/10)*10)
        let latest=receiving ? points.last?[keyPath:value] : nil
        VStack(alignment:.leading,spacing:5) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                Text(latest.map {"\(Int($0.rounded())) \(unit)"} ?? "— \(unit)").monospacedDigit()
            }
            HStack(spacing:6) {
                VStack(alignment:.trailing) {
                    Text("\(Int(high))"); Spacer(); Text("\(Int(low))")
                }.font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                Canvas { context, size in
                    var grid=Path()
                    for y in [CGFloat(1),size.height/2,size.height-1] {
                        grid.move(to:CGPoint(x:0,y:y));grid.addLine(to:CGPoint(x:size.width,y:y))
                    }
                    context.stroke(grid,with:.color(.secondary.opacity(0.25)),lineWidth:1)
                    var path=Path(), starts=Path(), previousSegment: Int?
                    for point in points {
                        guard let reading=point[keyPath:value] else {previousSegment=nil;continue}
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
                .font(.caption2).foregroundStyle(.secondary)
        }
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(title)
        .accessibilityValue(latest.map {"\(Int($0.rounded())) \(unit)"} ?? "Waiting for data")
    }
}
