import AppKit
import SwiftUI
import HaloCore

// Pieces of Home (DESIGN-v2 §7.2): the window notch that drops open into the prompter, sheet tiles,
// the import sheet, the delete toast.

/// Named coordinate space of the main window's root; sheet frames for the zoom are measured in it.
let mainRootSpace = "halo.mainRoot"

// MARK: - Window notch (hover = preview, click = Go live)

/// The small black notch hanging from the top-centre of the window. Hover for 250 ms and it drops open into
/// a live preview of your next line (the mini prompter); click goes live. Mouse-out closes it at once.
struct HomeWindowNotch: View {
    var lines: [String]
    var lit: Bool
    var enabled: Bool
    var onGo: () -> Void
    /// Snapshot/preview: force the open state.
    var forceOpen = false

    @State private var open = false
    @State private var hoverTask: Task<Void, Never>?
    @State private var openHeight: CGFloat = 104
    @State private var pressed = false
    @Environment(\.colorScheme) private var scheme

    private static let closed = CGSize(width: 132, height: 26)
    private static let openWidth: CGFloat = 452

    var body: some View {
        let isOpen = (open || forceOpen) && enabled && !lines.isEmpty
        let size = isOpen ? CGSize(width: Self.openWidth, height: openHeight) : Self.closed
        ZStack(alignment: .top) {
            NotchShape(shoulder: isOpen ? 9 : 7, bottomRadius: isOpen ? 22 : Self.closed.height * 0.42)
                .fill(HaloColor.notch)
                .overlay(NotchShape(shoulder: isOpen ? 9 : 7, bottomRadius: isOpen ? 22 : Self.closed.height * 0.42)
                    .stroke(HaloColor.notchEdge, lineWidth: 1))
                .frame(width: size.width, height: size.height)
            // Closed: the ring, idle (white) or lit (live).
            HaloRing(lit: lit, size: 11, lineWidth: 1.8, idle: .white.opacity(0.75))
                .padding(.top, (Self.closed.height - 11) / 2)
                .opacity(isOpen ? 0 : 1)
            // Open: the prompter, revealed as the shape grows (not scaled: text never stretches).
            MiniPrompter(lines: lines, reading: (0, 0), width: Self.openWidth, fontSize: 17, shoulder: 9, elapsed: nil,
                         status: "Click to go live  ⌘↩", lit: lit)
                .fixedSize()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { openHeight = $0 }
                .opacity(isOpen ? 1 : 0)
                .frame(width: Self.openWidth, alignment: .top)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipShape(Rectangle())
        .scaleEffect(pressed ? 0.985 : 1, anchor: .top)
        .shadow(color: .black.opacity(isOpen ? (scheme == .dark ? 0.6 : 0.25) : 0), radius: 18, y: 8)
        .shadow(color: HaloColor.haloGlow.opacity(lit ? 0.35 : 0), radius: 10, y: 3)
        .contentShape(Rectangle())
        .onHover { h in
            hoverTask?.cancel()
            if h {
                hoverTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(250))
                    guard !Task.isCancelled else { return }
                    withAnimation(HaloMotion.respecting(HaloMotion.settle)) { open = true }
                }
            } else {
                withAnimation(HaloMotion.respecting(HaloMotion.snap)) { open = false }
            }
        }
        .simultaneousGesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in if !pressed { withAnimation(HaloMotion.snap) { pressed = true } } }
            .onEnded { _ in
                withAnimation(HaloMotion.snap) { pressed = false }
                guard enabled else { return }
                withAnimation(HaloMotion.respecting(HaloMotion.snap)) { open = false }
                onGo()
            })
        .help(enabled ? "Go live" : "")
        .accessibilityElement()
        .accessibilityLabel("Go live")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if enabled { onGo() } }
        .frame(width: Self.openWidth, height: max(openHeight, Self.closed.height), alignment: .top)
    }
}

// MARK: - Sheet tile

/// One sheet in the Scripts grid: a page (or blank page / import well) with its caption underneath.
/// Hover lifts it 2 pt and deepens its shadow (no scale); press settles it; keyboard focus draws the system
/// focus ring around the sheet.
struct SheetTile<Page: View>: View {
    var title: String
    var meta: String
    var focused = false
    var lift = true
    var action: () -> Void
    @ViewBuilder var page: Page

    static var size: CGSize { CGSize(width: 196, height: 128) }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                page.frame(width: Self.size.width, height: Self.size.height)
                PageCaption(title: title, meta: meta)
                    .frame(width: Self.size.width, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(SheetButtonStyle(focused: focused, lift: lift))
        .accessibilityLabel(title)
        .accessibilityHint(meta)
    }
}

private struct SheetButtonStyle: ButtonStyle {
    var focused: Bool
    var lift: Bool
    func makeBody(configuration: Configuration) -> some View {
        SheetBody(configuration: configuration, focused: focused, lift: lift)
    }

    private struct SheetBody: View {
        let configuration: Configuration
        var focused: Bool
        var lift: Bool
        @State private var hover = false
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            let pressed = configuration.isPressed
            let up = lift && hover && !pressed
            configuration.label
                .background(alignment: .top) {
                    // The lift shadow sits under the page only (not the caption).
                    RoundedRectangle(cornerRadius: HaloRadius.page, style: .continuous)
                        .fill(Color.black.opacity(0.001))
                        .frame(width: SheetTile<EmptyView>.size.width, height: SheetTile<EmptyView>.size.height)
                        .shadow(color: .black.opacity(up ? (scheme == .dark ? 0.5 : 0.13) : 0), radius: up ? 14 : 4, y: up ? 8 : 2)
                }
                .overlay(alignment: .top) {
                    if focused {
                        RoundedRectangle(cornerRadius: HaloRadius.page + 3, style: .continuous)
                            .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3)
                            .frame(width: SheetTile<EmptyView>.size.width + 6, height: SheetTile<EmptyView>.size.height + 6)
                            .offset(y: -3)
                            .allowsHitTesting(false)
                    }
                }
                .offset(y: up ? -2 : 0)
                .scaleEffect(pressed ? 0.985 : 1, anchor: .center)
                .animation(HaloMotion.respecting(HaloMotion.snap), value: up)
                .animation(pressed ? nil : HaloMotion.respecting(HaloMotion.snap), value: pressed)
                .onHover { hover = $0 }
        }
    }
}

/// The import sheet: a dashed well that takes dropped files (Keynote, PowerPoint, Word, text).
struct ImportWell: View {
    var targeted: Bool
    var body: some View {
        let s = RoundedRectangle(cornerRadius: HaloRadius.page, style: .continuous)
        VStack(spacing: 8) {
            Image(systemName: targeted ? "arrow.down.doc.fill" : "arrow.down.doc")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(targeted ? HaloColor.ink : HaloColor.inkSecondary)
            Text(targeted ? "Drop to import" : "Drop a file").font(HaloType.sf(12))
                .foregroundStyle(targeted ? HaloColor.ink : HaloColor.inkSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(s.fill(targeted ? HaloColor.well : Color.clear))
        .background(s.strokeBorder(targeted ? HaloColor.inkSecondary : HaloColor.hairlineStrong,
                                   style: StrokeStyle(lineWidth: targeted ? 1.5 : 1.2, dash: [5, 4])))
        .contentShape(s)
        .animation(HaloMotion.respecting(HaloMotion.hover), value: targeted)
    }
}

// MARK: - Toolbar pieces

/// The hidden-from-screen-share pill. Click runs the check (a real capture, the way Zoom does it).
struct SharePill: View {
    var hidden: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Group {
                if hidden {
                    StatusItem(symbol: "eye.slash", text: "Hidden from screen share", ok: true)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "eye").font(.system(size: 11.5, weight: .medium))
                        Text("Visible in screen share. Check").font(HaloType.sf(12))
                    }
                    .foregroundStyle(HaloColor.skipped)
                }
            }
            .padding(.horizontal, 12).frame(height: 30)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .haloGlass(in: Capsule())
        .help("Check that people watching your screen share can't see the prompter")
    }
}

/// Search field that grows out of the magnifier button.
struct HomeSearchField: View {
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    var onClose: () -> Void
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium))
                .foregroundStyle(HaloColor.inkSecondary)
            TextField("Search scripts", text: $text)
                .textFieldStyle(.plain)
                .font(HaloType.sf(12.5))
                .focused(focus)
                .onExitCommand(perform: onClose)
                .frame(width: 170)
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(HaloColor.inkTertiary)
            }
            .buttonStyle(.plain)
            .help("Close search")
        }
        .padding(.leading, 11).padding(.trailing, 8).frame(height: 30)
        .haloGlass(in: Capsule())
    }
}

/// The "Recent ⌄" sort control.
struct SortMenu: View {
    @Binding var sort: HomeStore.Sort
    var body: some View {
        Menu {
            Picker("Sort by", selection: $sort) {
                ForEach(HomeStore.Sort.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 4) {
                Text(sort.label)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .font(HaloType.sf(12.5, .medium)).foregroundStyle(HaloColor.inkSecondary)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Sort scripts")
    }
}

// MARK: - Toast

/// "“Wedding toast” deleted. Undo" — floats at the bottom for a few seconds after a delete.
struct UndoToast: View {
    var text: String
    var onUndo: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Text(text).font(HaloType.sf(12.5)).foregroundStyle(HaloColor.ink).lineLimit(1)
            Button("Undo", action: onUndo)
                .buttonStyle(.plain)
                .font(HaloType.sf(12.5, .semibold)).foregroundStyle(HaloColor.ink)
        }
        .padding(.horizontal, 16).frame(height: 36)
        .haloGlass(in: Capsule())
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
