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
    var surface: Color {color(0xFFFFFF,0x212434,0xFFFBF4)}
    var ink: Color {color(0x143A3D,0xF1EDFF,0x413224)}
    var line: Color {color(0xC5D4D1,0x45465C,0xDECDB9)}
    var pacer: Color {color(0x123D43,0x2B2544,0x493629)}
    var orb: Color {color(0x315E62,0x514366,0x70533C)}
    var pacerMuted: Color {color(0xC7DFDD,0xDED5EE,0xEADAC3)}
    var secondary: Color {color(0x214D52,0x443951,0x5D4533)}
    var primary: Color {color(0xBFE9D8,0xE0D4FF,0xF4D6A6)}
    var primaryInk: Color {color(0x11342E,0x302347,0x3D2C18)}
    var accent: Color {color(0x17645C,0xD1BCFF,0x794A25)}
    var inhale: Color {color(0xD0E7D6,0xE0D4FF,0xF4DDB5)}
    var exhale: Color {color(0x9CCCC7,0xC0B6E1,0xDCB99B)}
    var hold: Color {color(0xFFDF92,0xFFE294,0xFFDF83)}
    var secondaryTrace: Color {color(0xE5C6F3,0xAECFC6,0xA6E0D8)}
}

struct PacerButtonStyle: ButtonStyle {
    let theme: PracticeTheme
    let primary: Bool
    @Environment(\.isEnabled) private var enabled
    init(theme: PracticeTheme, primary: Bool = true) { self.theme=theme; self.primary=primary }
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(primary ? .medium : .semibold))
            .padding(.horizontal,12)
            .padding(.vertical,6)
            .frame(minHeight:44)
            .foregroundStyle(primary ? theme.primaryInk : Color.white)
            .background {
                RoundedRectangle(cornerRadius:13)
                    .fill((primary ? theme.primary : theme.secondary).opacity(enabled ? 1 : 0.62))
            }
            .overlay { RoundedRectangle(cornerRadius:13).strokeBorder(theme.pacerMuted.opacity(primary ? 0 : 0.7)) }
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
