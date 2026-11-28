import SwiftUI

struct AudioCredit: Decodable {
    struct Use: Decodable { let label: String }
    struct Source: Decodable { let title: String; let url: URL }
    let asset: String
    let uses: [Use]
    let title: String
    let author: String
    let sourceUrl: URL
    let license: String
    let licenseUrl: URL
    let adaptation: String
    let via: [Source]

    static func load(from bundle: Bundle = .main) throws -> [AudioCredit] {
        guard let url = bundle.url(forResource: "sound-credits", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode([AudioCredit].self, from: Data(contentsOf: url))
    }
}

struct AudioCreditsView: View {
    private static let recordings = try? AudioCredit.load()

    var body: some View {
        List {
            if let recordings = Self.recordings {
                ForEach(recordings, id: \.asset) { recording in
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Link(recording.title, destination: recording.sourceUrl)
                            Text(recording.author)
                        }
                        Text(recording.adaptation)
                        ForEach(recording.via, id: \.url) { source in
                            Link(source.title, destination: source.url)
                        }
                        Link(recording.license, destination: recording.licenseUrl)
                    } header: {
                        Text(recording.uses.map(\.label).joined(separator: " · "))
                            .textCase(nil)
                    }
                }
            } else {
                Text("The audio credits could not be loaded.")
            }
        }
        .navigationTitle("Audio credits")
        .navigationBarTitleDisplayMode(.inline)
    }
}
