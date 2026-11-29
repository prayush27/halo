import AppKit
import SwiftUI

// Halo components (v3, "Black Glass", docs/design/DESIGN-v3.md).
// Native controls first. Actions are plain text buttons: no pills, no keycaps, no icon-per-label.

/// A plain text action: secondary ink, ink on hover, a faint wash while pressed.
struct HaloButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        QuietButton(configuration: configuration)
    }

    private struct QuietButton: View {
        let configuration: ButtonStyleConfiguration
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let pressed = configuration.isPressed
            let shape = RoundedRectangle(cornerRadius: HaloRadius.control, style: .continuous)
            configuration.label
                .font(HaloType.sf(13, .medium))
                .foregroundStyle(hover ? HaloColor.ink : HaloColor.inkSecondary)
                .padding(.horizontal, 8)
                .frame(height: 32)
                .background(shape.fill(HaloColor.ink.opacity(pressed ? 0.08 : (hover ? 0.05 : 0))))
                .contentShape(shape)
                .opacity(enabled ? 1 : 0.4)
                .animation(pressed ? nil : HaloMotion.snap, value: pressed)
                .onHover { h in withAnimation(HaloMotion.hover) { hover = h } }
        }
    }
}

extension ButtonStyle where Self == HaloButtonStyle {
    static var haloQuiet: HaloButtonStyle { HaloButtonStyle() }
}
