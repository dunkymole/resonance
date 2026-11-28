import SwiftUI

enum PracticeTheme: String, CaseIterable {
    case tide, dusk, dune
    var name: String {rawValue.capitalized}
    var isDark: Bool {self == .dusk}
    private func color(_ tide: UInt32, _ dusk: UInt32, _ dune: UInt32) -> Color {
        let hex: UInt32
        switch self {case .tide: hex=tide;case .dusk: hex=dusk;case .dune: hex=dune}
        return Color(.sRGB,red:Double((hex >> 16) & 255)/255,
                     green:Double((hex >> 8) & 255)/255,blue:Double(hex & 255)/255,opacity:1)
    }
    var page: Color {color(0xEDF3F2,0x151723,0xF6F0E5)}
    var pacer: Color {color(0x123D43,0x2B2544,0x493629)}
    var primary: Color {color(0xBFE9D8,0xE0D4FF,0xF4D6A6)}
    var primaryInk: Color {color(0x11342E,0x302347,0x3D2C18)}
    var accent: Color {color(0x17645C,0xD1BCFF,0x794A25)}
    var secondaryTrace: Color {color(0xE5C6F3,0xAECFC6,0xA6E0D8)}
}

struct PacerButtonStyle: ButtonStyle {
    let theme: PracticeTheme
    @Environment(\.isEnabled) private var enabled
    init(theme: PracticeTheme) { self.theme=theme }
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth:.infinity,minHeight:44)
            .foregroundStyle(theme.primaryInk)
            .background(theme.primary.opacity(enabled ? 1 : 0.62),in:RoundedRectangle(cornerRadius:14))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}
