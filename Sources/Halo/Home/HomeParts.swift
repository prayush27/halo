import AppKit
import SwiftUI
import HaloCore

// Pieces of the main window: titlebar buttons, the undo toast, the drag strip. (The lens is in HomeLens, the
// library rows in HomeLibrary, the glass controls in HomeCluster.)

// MARK: - Titlebar

/// A titlebar glyph button (gear, plus, back): ink2, a quiet fill on hover, no border, no glass.
struct TitlebarButton: View {
    var symbol: String
    var help: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .regular))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(TitlebarButtonStyle())
        .help(help)
        .accessibilityLabel(help)
    }
}

struct TitlebarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { StyledBody(configuration: configuration) }
    private struct StyledBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var hover = false
        var body: some View {
            configuration.label
                .foregroundStyle(hover ? HaloColor.ink : HaloColor.ink2)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(configuration.isPressed ? HaloColor.selected : (hover ? HaloColor.hover : .clear)))
                .onHover { hover = $0 }
        }
    }
}

// MARK: - Toast

/// "“Best man toast” deleted   Undo" — rises at the bottom for a few seconds after a delete.
struct UndoToast: View {
    var text: String
    var onUndo: () -> Void
    var body: some View {
        HStack(spacing: 16) {
            Text(text).font(HaloFont.body).foregroundStyle(HaloColor.ink).lineLimit(1)
            Button("Undo", action: onUndo)
                .buttonStyle(.plain)
                .font(HaloFont.bodyStrong).foregroundStyle(HaloColor.ink)
        }
        .padding(.horizontal, 16).frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(HaloColor.raised)
            .shadow(color: .black.opacity(0.18), radius: 16, y: 6))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HaloColor.hairline))
    }
}

// MARK: - Window drag strip

/// The top strip of a full-size-content window: drag it to move the window, double-click to zoom (the
/// titlebar's own behaviour, which SwiftUI content would otherwise swallow).
struct WindowDragStrip: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.performZoom(nil); return }
            window?.performDrag(with: event)
        }
    }
}
