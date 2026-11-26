import AppKit
import SwiftUI
import HaloCore

/// The main window's root: Home, or the editor zoomed out of the sheet you clicked (DESIGN-v2 §7.2,
/// "zoom from the sheet", `HaloMotion.stage`). "‹ Scripts" (`MainNavigation.shared.showHome()`) shrinks the
/// editor back into its sheet. Home stays alive underneath (frozen) so its scroll position and sheet frames
/// are still there for the way back.
struct MainRootView: View {
    @ObservedObject private var nav = MainNavigation.shared
    @State private var editorID: UUID?
    @State private var progress: Double = 0
    @State private var source: ZoomSource?
    @State private var generation = 0
    /// Snapshots: freeze the zoom into this script at this progress.
    static var debugZoom: (id: UUID, progress: Double)?

    var body: some View {
        GeometryReader { geo in
            let full = CGRect(origin: .zero, size: geo.size)
            ZStack(alignment: .topLeading) {
                HomeView(active: editorID == nil)
                    .environment(\.homeHiddenSheet, editorID == nil ? nil : source?.docID)
                    .environment(\.homeHiddenHero, editorID != nil && source?.isHero == true)
                    .modifier(HomeRecede(progress: progress, focus: source?.rect ?? full))
                    .allowsHitTesting(editorID == nil)
                    .accessibilityHidden(editorID != nil)

                if editorID != nil {
                    EditorView()
                        .overlay(alignment: .topLeading) { temporaryBackButton }
                        .modifier(ZoomEffect(progress: progress, source: source?.rect ?? full, container: geo.size,
                                             cover: source.map { AnyView(ZoomCover(source: $0)) }))
                        .zIndex(1)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .coordinateSpace(.named(mainRootSpace))
            .onChange(of: nav.screen) { _, screen in transition(to: screen, full: full) }
            .task {
                guard let z = Self.debugZoom else { return }
                try? await Task.sleep(for: .milliseconds(350))
                AppModel.shared.selectedID = z.id
                source = ZoomSource.make(id: z.id, rect: nav.sheetFrames[z.id], nav: nav)
                editorID = z.id
                progress = z.progress
            }
        }
        .ignoresSafeArea()
        .background(HaloColor.canvas)
    }

    // TEMP(home): a minimal "‹ Scripts" so navigation works before the editor adds its own toolbar button.
    // Hidden as soon as the editor sets `MainNavigation.shared.editorHasBackButton = true`. Remove then.
    @ViewBuilder
    private var temporaryBackButton: some View {
        if !nav.editorHasBackButton {
            Button { nav.showHome() } label: {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                    Text("Scripts").font(HaloType.sf(12, .medium))
                }
                .foregroundStyle(HaloColor.inkSecondary)
                .padding(.horizontal, 9).frame(height: 22)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .haloGlass(in: Capsule())
            .keyboardShortcut("[", modifiers: .command)
            .help("Back to your scripts (⌘[)")
            .padding(.leading, 84).padding(.top, 7)
        }
    }

    private func transition(to screen: MainNavigation.Screen, full: CGRect) {
        generation += 1
        let gen = generation
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let anim: Animation = reduce ? .easeInOut(duration: 0.2) : HaloMotion.stage
        switch screen {
        case .editor(let id):
            if editorID != nil, progress > 0.5 {
                // Editor → another script (e.g. picked in its sidebar): no zoom, just switch.
                editorID = id
                return
            }
            HomeStore.shared.frozen = true
            source = reduce ? nil : ZoomSource.make(id: id, rect: nav.zoomSource, nav: nav)
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { editorID = id; progress = 0 }
            DispatchQueue.main.async {
                guard gen == generation else { return }
                withAnimation(anim) { progress = 1 }
            }
        case .home:
            guard editorID != nil else { return }
            HomeStore.shared.frozen = false
            let selected = AppModel.shared.selectedID
            if let selected { NotificationCenter.default.post(name: .haloHomeReveal, object: selected) }
            // Let Home lay out with the latest library (an edited script moves to the front), then fly back
            // into wherever its sheet is now.
            DispatchQueue.main.async {
                guard gen == generation else { return }
                var target = nav.returnTarget(for: selected)
                if let r = target, !r.insetBy(dx: 8, dy: 8).intersects(full) { target = nil }
                if reduce { target = nil }
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) {
                    source = target.map { ZoomSource.make(id: selected, rect: $0, nav: nav) } ?? ZoomSource.center(in: full, id: selected)
                }
                withAnimation(anim) { progress = 0 } completion: {
                    guard gen == generation else { return }
                    editorID = nil
                    source = nil
                }
            }
        }
    }
}

// MARK: - Zoom

/// Where the zoom starts/ends: a sheet in the grid, or the hero page.
struct ZoomSource {
    var rect: CGRect
    var docID: UUID?
    var isHero: Bool

    @MainActor
    static func make(id: UUID?, rect: CGRect?, nav: MainNavigation) -> ZoomSource? {
        guard let rect else { return nil }
        let hero = nav.heroFrame.map { $0.rect == rect } ?? false
        return ZoomSource(rect: rect, docID: id, isHero: hero)
    }

    /// No sheet on screen: shrink toward the middle (and fade).
    static func center(in full: CGRect, id: UUID?) -> ZoomSource {
        let w = full.width * 0.5, h = full.height * 0.5
        return ZoomSource(rect: CGRect(x: full.midX - w / 2, y: full.midY - h / 2, width: w, height: h), docID: nil, isHero: false)
    }
}

/// The editor, zoomed out of `source`: uniform scale from the sheet's width, cropped to the sheet's height,
/// with the sheet's paper dissolving into the editor as it grows. Pure function of `progress`, so it is
/// interruptible and reverses exactly.
private struct ZoomEffect: ViewModifier, Animatable {
    var progress: Double
    var source: CGRect
    var container: CGSize
    var cover: AnyView?

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let p = CGFloat(progress)
        let W = max(1, container.width), H = max(1, container.height)
        let s0 = max(0.05, source.width / W)
        let scale = s0 + (1 - s0) * p
        let h0 = min(H, source.height / s0)
        let visibleH = h0 + (H - h0) * p
        let radius = (HaloRadius.page / s0) * (1 - p)
        let ox = source.minX * (1 - p), oy = source.minY * (1 - p)
        // The editor appears quickly; the sheet's own paper fades a little later so the hand-off reads as
        // the page opening, not a crossfade.
        let editorAlpha = LaunchTimeline.clamp(Double(p - 0.04) / 0.32)
        let coverAlpha = 1 - LaunchTimeline.clamp(Double(p - 0.06) / 0.30)
        let fullyOpen = p >= 0.999
        content
            .opacity(editorAlpha)
            .overlay(alignment: .topLeading) {
                if let cover, coverAlpha > 0.001, !fullyOpen {
                    cover
                        .frame(width: source.width, height: source.height)
                        .scaleEffect(1 / s0, anchor: .topLeading)
                        .frame(width: W, height: h0, alignment: .topLeading)
                        .opacity(coverAlpha)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: W, height: H, alignment: .topLeading)
            .mask(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .frame(width: W, height: fullyOpen ? H : visibleH)
            }
            .background(alignment: .topLeading) {
                // The card's shadow while it flies.
                if !fullyOpen {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(HaloColor.page)
                        .frame(width: W, height: visibleH)
                        .shadow(color: .black.opacity(0.22 * Double(sin(.pi * p))), radius: 40 / scale, y: 16 / scale)
                        .opacity(Double(min(1, p * 6)))
                }
            }
            .scaleEffect(scale, anchor: .topLeading)
            .offset(x: ox, y: oy)
            .allowsHitTesting(p > 0.9)
    }
}

/// The sheet's paper drawn over the editor at the start of the zoom (so it starts as exactly the thing you
/// clicked).
private struct ZoomCover: View {
    var source: ZoomSource
    @ObservedObject private var store = HomeStore.shared
    @ObservedObject private var progress = ReadingProgress.shared

    var body: some View {
        if let id = source.docID, let d = store.docs.first(where: { $0.id == id }) {
            let s = store.summary(d)
            if source.isHero {
                let hero = s.heroLines(leftOffWord: progress[id]?.word)
                ScriptPage(lines: hero.lines, points: d.mode == .points, leftOff: hero.mark, size: 18, padding: 32)
            } else {
                ScriptPage(lines: s.thumbLines, points: d.mode == .points)
            }
        } else {
            RoundedRectangle(cornerRadius: HaloRadius.page, style: .continuous).fill(HaloColor.page)
        }
    }
}

/// Home while the editor zooms over it: it falls back a little and fades, centred on the sheet.
private struct HomeRecede: ViewModifier, Animatable {
    var progress: Double
    var focus: CGRect
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }
    func body(content: Content) -> some View {
        content
            .scaleEffect(1 - 0.035 * progress, anchor: UnitPoint(x: 0.5, y: 0.35))
            .opacity(1 - 0.85 * progress)
            .opacity(progress >= 0.999 ? 0 : 1)
    }
}

// MARK: - Environment

private struct HomeHiddenSheetKey: EnvironmentKey { static let defaultValue: UUID? = nil }
private struct HomeHiddenHeroKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// The sheet that is currently flying (zoom): Home hides its own copy.
    var homeHiddenSheet: UUID? {
        get { self[HomeHiddenSheetKey.self] }
        set { self[HomeHiddenSheetKey.self] = newValue }
    }
    var homeHiddenHero: Bool {
        get { self[HomeHiddenHeroKey.self] }
        set { self[HomeHiddenHeroKey.self] = newValue }
    }
}
