import SwiftUI
import UniformTypeIdentifiers

extension Stamp {
    var day: String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: zone)
        format.dateFormat = "yyyy-MM-dd"
        return format.string(from: wall)
    }
}

struct Entry: Codable, Identifiable {
    var id = UUID()
    var time = Stamp()
    var morning: Bool
    var nightID: UUID?
    var ratings = [String: Int]()
    var context = ""
    var skipped = false
    var title: String { morning ? "Morning" : "Evening" }
    static let morningFields = ["Fatigue", "Sleepiness", "Tension", "Refreshed", "Strap comfort"]
    var summary: String {
        if skipped { return "Skipped" }
        return ratings.keys.sorted().map { "\($0) \(ratings[$0]!)" }.joined(separator: " · ")
    }

    static func preceding(_ time: Date, nights: [Night]) -> UUID? {
        nights.filter { night in
            guard !night.nap, let end = night.end else { return false }
            return (0...43200).contains(time.timeIntervalSince(end.wall))
        }.max { $0.end!.wall < $1.end!.wall }?.id
    }

    static func linked(_ entries: [Entry], nights: [Night]) -> [Entry] {
        var result = entries
        for night in nights.filter({ !$0.nap }).sorted(by: { $0.start.wall < $1.start.wall }) {
            guard !result.contains(where: { !$0.morning && $0.nightID == night.id }) else { continue }
            let candidates = result.indices.filter { i in
                let entry = result[i]
                return !entry.morning && entry.nightID == nil &&
                    (0...43200).contains(night.start.wall.timeIntervalSince(entry.time.wall))
            }
            if let i = candidates.max(by: { result[$0].time.wall < result[$1].time.wall }) {
                result[i].nightID = night.id
            }
        }
        return result
    }
}

struct LocalJSON: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data
    init<T: Encodable>(_ value: T) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        data = try encoder.encode(value)
    }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct EntryEditor: View {
    @State var entry: Entry
    let save: (Entry?) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var failed = false

    private func rating(_ field: String, _ low: String, _ high: String, limit: Int = 10) -> some View {
        Picker(field, selection: Binding(get: { entry.ratings[field] }, set: { entry.ratings[field] = $0 })) {
            Text("Skip").tag(Int?.none)
            ForEach(0...limit, id: \.self) { n in
                Text("\(n)" + (n == 0 ? " · " + low : n == limit ? " · " + high : "")).tag(Optional(n))
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Text(entry.time.day + " · " + entry.time.zone)
                if entry.morning {
                    Section("0 none · 10 extreme") {
                        ForEach(Entry.morningFields.prefix(3), id: \.self) { rating($0, "None", "Extreme") }
                    }
                    Section("0 not at all · 10 completely") {
                        rating("Refreshed", "Not at all", "Completely")
                        rating("Strap comfort", "Uncomfortable", "Very comfortable")
                    }
                    rating("Remembered awakenings", "None", "20 or more", limit: 20)
                } else {
                    Section("0 none · 10 extreme") { rating("Stress", "None", "Extreme") }
                    TextField("Optional context, e.g. exercise or caffeine", text: $entry.context, axis: .vertical)
                }
                Button("Save check-in") {
                    entry.skipped = false
                    finish(entry)
                }
                Button("Skip check-in") {
                    entry.skipped = true
                    entry.ratings = [:]
                    entry.context = ""
                    finish(entry)
                }
                Button("Delete entry", role: .destructive) { finish(nil) }
                if failed { Text("Couldn’t save changes.") }
            }
            .navigationTitle(entry.title)
            .toolbar { Button("Cancel") { dismiss() } }
        }
    }

    func finish(_ value: Entry?) {
        if save(value) { dismiss() } else { failed = true }
    }
}

struct WeekReview: View {
    let entries: [Entry]
    let nights: [Night]
    let files: NightFiles
    @State private var offset = 0
    @State private var coverage = [UUID: String]()

    static func days(ending: Stamp, offset: Int) -> [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: ending.zone) ?? .current
        return (-6...0).compactMap { delta in
            calendar.date(byAdding: .day, value: delta + offset * 7, to: ending.wall).map {
                Stamp(wall: $0, zone: ending.zone).day
            }
        }
    }

    var body: some View {
        let days = Self.days(ending: Stamp(), offset: offset)
        let week = entries.filter { days.contains($0.time.day) && !$0.skipped }
        let recordings = nights.filter { !$0.nap && days.contains(($0.end ?? $0.start).day) }
        List {
            Section {
                Button("Previous seven days") { offset -= 1 }
                Button("Next seven days") { offset += 1 }.disabled(offset == 0)
                Text("\(recordings.count) overnight recordings · naps excluded")
                Text("Compare your morning ratings with heart rate and beat-to-beat variability (RMSSD). Medians include only usable five-minute windows and may include awake time.")
                ForEach(Entry.morningFields + ["Stress", "Remembered awakenings"], id: \.self) { field in
                    let values = week.filter { $0.ratings[field] != nil }
                    let count = Set(values.map { $0.time.day }).count
                    Text("\(field) · \(values.count) entries · \(7 - count) missing days")
                }
            }
            ForEach(days, id: \.self) { day in
                Section(day) {
                    let daily = entries.filter { $0.time.day == day }
                    if daily.isEmpty { Text("No check-ins") }
                    ForEach(daily) { entry in Text(entry.title + " · " + entry.summary) }
                    ForEach(recordings.filter { ($0.end ?? $0.start).day == day }) { night in
                        let linked = entries.filter { $0.nightID == night.id }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Evening before · " + (linked.first { !$0.morning }?.summary ?? "Missing"))
                            Text(night.interrupted ? "Interrupted recording" : "Overnight recording").bold()
                            if let value = coverage[night.id] {
                                Text(value)
                            } else { Text("Coverage unavailable") }
                            Text("Morning after · " + (linked.first { $0.morning }?.summary ?? "Missing"))
                        }
                    }
                }
            }
        }
        .navigationTitle("Weekly review")
        .task(id: offset) {
            for night in recordings {
                let value = await Task.detached { [files] in
                    guard let events = try? files.events(night.id) else { return String?.none }
                    let report = NightExport(night: night, events: events)
                    let scale = 100 / max(1, night.duration)
                    return report.summary.text + "\n" + report.motion.positionSummary + "\n" + String(format: "RR %.1f%% · motion %.1f%% coverage", report.rr.covered * scale, report.motion.covered * scale)
                }.value
                if Task.isCancelled { return }
                coverage[night.id] = value
            }
        }
    }
}
