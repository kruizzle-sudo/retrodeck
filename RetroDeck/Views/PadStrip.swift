import SwiftUI

/// Row of sound-effect pads. Scrolls sideways when the window is too narrow for all eight.
struct PadStrip: View {
    @EnvironmentObject private var sfx: SFXEngine
    @Environment(\.theme) private var theme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(minWidth: 52)
            ScrollView(.horizontal, showsIndicators: false) { row(minWidth: 62) }
        }
        .frame(height: 54)
    }

    private func row(minWidth: CGFloat) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(SFXPad.allCases.enumerated()), id: \.element) { index, pad in
                Button { sfx.trigger(pad) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: pad.symbol).font(.system(size: 17, weight: .bold))
                        Text(pad.title).font(.system(size: 8, weight: .heavy, design: .monospaced))
                    }
                    .frame(minWidth: minWidth, maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(PadStyle(color: color(index), lit: sfx.active.contains(pad)))
                .accessibilityLabel(pad.title.capitalized)
            }
        }
    }

    private func color(_ i: Int) -> Color {
        [theme.accent, theme.meter[1], theme.meter[0], theme.meter[2],
         theme.display, theme.accent, theme.meter[1], theme.meter[0]][i % 8]
    }
}

/// Rubber drum pad that glows while its effect is sounding.
private struct PadStyle: ButtonStyle {
    let color: Color
    let lit: Bool
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        let on = lit || configuration.isPressed
        configuration.label
            .foregroundStyle(on ? Color.black.opacity(0.85) : color)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(on ? color : theme.panel)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(color.opacity(on ? 1 : 0.55), lineWidth: 1.5))
                    .shadow(color: on ? color.opacity(0.9) : .black.opacity(0.4), radius: on ? 10 : 2, y: on ? 0 : 2)
            )
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.easeOut(duration: 0.08), value: on)
    }
}
