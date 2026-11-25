import AppKit
import SwiftUI

/// The Halo mark: a glowing ring around a dark camera lens.
struct HaloMark: View {
    var size: CGFloat = 120
    var animated = true
    @State private var breathe = false

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [HaloPalette.accent.opacity(0.35), .clear],
                                     center: .center, startRadius: size * 0.18, endRadius: size * 0.5))
                .scaleEffect(breathe ? 1.08 : 0.96)
            Circle()
                .stroke(AngularGradient(colors: [HaloPalette.accent, Color(red: 1, green: 0.95, blue: 0.85),
                                                 HaloPalette.accent, Color(red: 1, green: 0.62, blue: 0.3), HaloPalette.accent],
                                        center: .center),
                        lineWidth: size * 0.075)
                .frame(width: size * 0.62, height: size * 0.62)
                .shadow(color: HaloPalette.accent.opacity(0.9), radius: size * 0.06)
                .shadow(color: HaloPalette.accent.opacity(0.5), radius: size * 0.16)
            Circle()
                .fill(RadialGradient(colors: [Color(red: 0.13, green: 0.15, blue: 0.22), .black],
                                     center: UnitPoint(x: 0.4, y: 0.35), startRadius: 0, endRadius: size * 0.16))
                .frame(width: size * 0.26, height: size * 0.26)
                .overlay(Circle().fill(.white.opacity(0.55)).frame(width: size * 0.04).offset(x: -size * 0.035, y: -size * 0.035))
        }
        .frame(width: size, height: size)
        .onAppear {
            guard animated else { return }
            withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) { breathe = true }
        }
    }
}

@MainActor
enum HaloBrand {
    /// Menu bar template image matching the app icon: a ring around a lens dot.
    static func menuBarImage() -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
            let ring = NSBezierPath(ovalIn: r.insetBy(dx: 2.6, dy: 2.6))
            ring.lineWidth = 1.9
            NSColor.black.setStroke(); ring.stroke()
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: r.midX - 2.4, y: r.midY - 2.4, width: 4.8, height: 4.8)).fill()
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "Halo"
        return img
    }
}
