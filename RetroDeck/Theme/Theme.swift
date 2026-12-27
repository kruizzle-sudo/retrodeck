import SwiftUI
import UIKit

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }

    private func adjusted(_ amount: CGFloat) -> Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        let target: CGFloat = amount >= 0 ? 1 : 0
        let t = abs(amount)
        return Color(.sRGB, red: Double(r + (target - r) * t), green: Double(g + (target - g) * t),
                     blue: Double(b + (target - b) * t), opacity: Double(a))
    }
    func lighter(_ amount: CGFloat = 0.2) -> Color { adjusted(amount) }
    func darker(_ amount: CGFloat = 0.2) -> Color { adjusted(-amount) }
}

struct Theme: Identifiable, Equatable {
    enum Surface { case brushedMetal, wood, matte, lcdGrid }
    /// `deck` is the turntable console; `clickWheel` swaps the Deck tab for an LCD and wheel.
    enum Layout { case deck, clickWheel }

    let id: String
    let name: String
    let tagline: String
    let surface: Surface
    let chassis: Color
    let chassisDark: Color
    let panel: Color        // recessed display background
    let ink: Color          // text on the chassis
    let inkDim: Color
    let display: Color      // glowing text on `panel`
    let accent: Color
    let platter: Color
    let vinyl: Color
    let labelA: Color
    let labelB: Color
    let meter: [Color]      // low, mid, high
    let fontDesign: Font.Design
    let isDark: Bool
    var layout: Layout = .deck

    static let all: [Theme] = [
        Theme(id: "technics", name: "Silver 1200", tagline: "Brushed aluminium, strobe red",
              surface: .brushedMetal,
              chassis: Color(hex: 0xC4C7CB), chassisDark: Color(hex: 0x8E9196), panel: Color(hex: 0x15171A),
              ink: Color(hex: 0x1A1B1D), inkDim: Color(hex: 0x4F5359), display: Color(hex: 0xFF7A45),
              accent: Color(hex: 0xE0442C), platter: Color(hex: 0x2B2D31), vinyl: Color(hex: 0x0D0D0F),
              labelA: Color(hex: 0xE0442C), labelB: Color(hex: 0xF2E2C4),
              meter: [Color(hex: 0x3DDC84), Color(hex: 0xFFC107), Color(hex: 0xFF3B30)],
              fontDesign: .default, isDark: false),
        Theme(id: "walnut", name: "Walnut '76", tagline: "Hi-fi wood grain, amber VFD",
              surface: .wood,
              chassis: Color(hex: 0x7A4A2B), chassisDark: Color(hex: 0x3E2415), panel: Color(hex: 0x1A120C),
              ink: Color(hex: 0xF1E3C8), inkDim: Color(hex: 0xB79A72), display: Color(hex: 0xFFB347),
              accent: Color(hex: 0xE8A33D), platter: Color(hex: 0x2A211B), vinyl: Color(hex: 0x100E0D),
              labelA: Color(hex: 0xC0392B), labelB: Color(hex: 0xF4E4BC),
              meter: [Color(hex: 0x9ACD32), Color(hex: 0xFFB347), Color(hex: 0xE4572E)],
              fontDesign: .serif, isDark: true),
        Theme(id: "neon", name: "Neon Club", tagline: "After-hours magenta and cyan",
              surface: .matte,
              chassis: Color(hex: 0x1A1530), chassisDark: Color(hex: 0x090712), panel: Color(hex: 0x07050E),
              ink: Color(hex: 0xF5F0FF), inkDim: Color(hex: 0x8B82B3), display: Color(hex: 0x00F0FF),
              accent: Color(hex: 0xFF2E93), platter: Color(hex: 0x15112A), vinyl: Color(hex: 0x08080F),
              labelA: Color(hex: 0xFF2E93), labelB: Color(hex: 0x00F0FF),
              meter: [Color(hex: 0x00F0FF), Color(hex: 0xB14AFF), Color(hex: 0xFF2E93)],
              fontDesign: .default, isDark: true),
        Theme(id: "cassette", name: "Cassette Beige", tagline: "Pocket-radio plastic, orange keys",
              surface: .matte,
              chassis: Color(hex: 0xE8DEC8), chassisDark: Color(hex: 0xCDBF9F), panel: Color(hex: 0x2B2A27),
              ink: Color(hex: 0x2B2A27), inkDim: Color(hex: 0x7C7565), display: Color(hex: 0xFF8A2A),
              accent: Color(hex: 0xF26B21), platter: Color(hex: 0x3A3833), vinyl: Color(hex: 0x1B1B1B),
              labelA: Color(hex: 0xF26B21), labelB: Color(hex: 0xF7F1E1),
              meter: [Color(hex: 0x6FBF73), Color(hex: 0xF2C14E), Color(hex: 0xE4572E)],
              fontDesign: .rounded, isDark: false),
        Theme(id: "lcd", name: "Pocket LCD", tagline: "Four shades of handheld green",
              surface: .lcdGrid,
              chassis: Color(hex: 0x9BBC0F), chassisDark: Color(hex: 0x7C9A0C), panel: Color(hex: 0x1F4A1F),
              ink: Color(hex: 0x0F380F), inkDim: Color(hex: 0x306230), display: Color(hex: 0x9BBC0F),
              accent: Color(hex: 0x0F380F), platter: Color(hex: 0x306230), vinyl: Color(hex: 0x0F380F),
              labelA: Color(hex: 0x8BAC0F), labelB: Color(hex: 0x9BBC0F),
              meter: [Color(hex: 0x9BBC0F), Color(hex: 0x8BAC0F), Color(hex: 0xCADC9F)],
              fontDesign: .monospaced, isDark: false),
        Theme(id: "vfd", name: "Midnight VFD", tagline: "Black glass, fluorescent teal",
              surface: .matte,
              chassis: Color(hex: 0x12171B), chassisDark: Color(hex: 0x050709), panel: Color(hex: 0x020405),
              ink: Color(hex: 0xCFEFF2), inkDim: Color(hex: 0x5E8A90), display: Color(hex: 0x5CFFE1),
              accent: Color(hex: 0x5CFFE1), platter: Color(hex: 0x0E1215), vinyl: Color(hex: 0x07090A),
              labelA: Color(hex: 0x1E6F73), labelB: Color(hex: 0x5CFFE1),
              meter: [Color(hex: 0x5CFFE1), Color(hex: 0x5CFFE1), Color(hex: 0xFF5C7A)],
              fontDesign: .monospaced, isDark: true),
        // The two click-wheel themes keep `panel` as a pale LCD in both bodies, with dark `display` text.
        Theme(id: "wheel", name: "Click Wheel", tagline: "Silver pocket player, blue menus",
              surface: .matte,
              chassis: Color(hex: 0xEDEEF0), chassisDark: Color(hex: 0xC9CCD1), panel: Color(hex: 0xE9EFF4),
              ink: Color(hex: 0x2B2D31), inkDim: Color(hex: 0x7C8087), display: Color(hex: 0x15181C),
              accent: Color(hex: 0x2D7FE3), platter: Color(hex: 0xD9DCE0), vinyl: Color(hex: 0x2A2C30),
              labelA: Color(hex: 0x2D7FE3), labelB: Color(hex: 0xDCE9FA),
              meter: [Color(hex: 0x2D7FE3), Color(hex: 0x2D7FE3), Color(hex: 0xE5484D)],
              fontDesign: .default, isDark: false, layout: .clickWheel),
        Theme(id: "wheel-onyx", name: "Click Wheel Onyx", tagline: "Black pocket player, blue menus",
              surface: .matte,
              chassis: Color(hex: 0x2C2D30), chassisDark: Color(hex: 0x111214), panel: Color(hex: 0xE9EFF4),
              ink: Color(hex: 0xF2F3F5), inkDim: Color(hex: 0x8C9097), display: Color(hex: 0x15181C),
              accent: Color(hex: 0x2D7FE3), platter: Color(hex: 0x1B1C1F), vinyl: Color(hex: 0x08080A),
              labelA: Color(hex: 0x2D7FE3), labelB: Color(hex: 0xDCE9FA),
              meter: [Color(hex: 0x2D7FE3), Color(hex: 0x2D7FE3), Color(hex: 0xE5484D)],
              fontDesign: .default, isDark: true, layout: .clickWheel),
    ]
}

private struct ThemeKey: EnvironmentKey { static let defaultValue = Theme.all[0] }
extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

@MainActor
final class ThemeStore: ObservableObject {
    @Published var currentID: String {
        didSet { UserDefaults.standard.set(currentID, forKey: "theme.id") }
    }
    var current: Theme { Theme.all.first { $0.id == currentID } ?? Theme.all[0] }

    init() {
        currentID = UserDefaults.standard.string(forKey: "theme.id") ?? Theme.all[0].id
    }
}
