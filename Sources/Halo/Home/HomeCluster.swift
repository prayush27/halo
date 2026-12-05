import AppKit
import SwiftUI
import HaloCore

// The glass cluster (DESIGN-v4 "Home"): Go live · Practice · Edit · …, floating at the bottom centre in one
// GlassEffectContainer. Going live, Go live morphs (glassEffectID) into Stop with the running clock and
// Practice and Edit dematerialize. ⌘↩ and ⌥⌘↩ are the Prompter menu's (they work from anywhere).
//
// `cacheDisplay` can't capture Liquid Glass (it samples the window server), so snapshot renders draw a static
// stand-in with the same shapes (`\.haloSnapshot`).

struct HomeCluster: View {
    var doc: ScriptDocument
    var live: Bool
    var onGoLive: () -> Void
    var onPractice: () -> Void
    var onEdit: () -> Void

    @Namespace private var glass
    @Environment(\.haloSnapshot) private var snapshot

    static let height: CGFloat = 36

    var body: some View {
        let empty = ScriptStats(doc, wpm: AppModel.shared.deskWPM).isEmpty
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                primary(disabled: empty && !live)
                    .glassEffectID("primary", in: glass)
                    .tourAnchor(.goLive)
                if !live {
                    secondary(symbol: "video", title: "Practice", help: "Practice on camera (⌥⌘↩)", action: onPractice)
                        .disabled(empty)
                        .glassEffectID("practice", in: glass)
                        .glassEffectTransition(.materialize)
                        .tourAnchor(.practice)
                    secondary(symbol: nil, title: "Edit", help: "Edit (⌘E)", action: onEdit)
                        .glassEffectID("edit", in: glass)
                        .glassEffectTransition(.materialize)
                        .tourAnchor(.edit)
                }
                more
                    .glassEffectID("more", in: glass)
            }
        }
        .controlSize(.large)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: live)
    }

    // MARK: Go live / Stop

    @ViewBuilder
    private func primary(disabled: Bool) -> some View {
        let label = HStack(spacing: 8) {
            if live {
                Circle().fill(Color.white).frame(width: 6, height: 6)
                Text("Stop")
                ClusterClock().foregroundStyle(Color.white.opacity(0.72))
            } else {
                Text("Go live")
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .padding(.horizontal, 6)
        .frame(height: Self.height - 8)
        .contentTransition(.opacity)

        if snapshot {
            Button(action: onGoLive) { label }
                .buttonStyle(SnapshotGlassStyle(prominent: true))
                .disabled(disabled)
                .help(live ? "Stop (⌘.)" : "Go live (⌘↩)")
        } else {
            Button(action: onGoLive) { label }
                .buttonStyle(.glassProminent)
                .tint(HaloColor.tally)
                .disabled(disabled)
                .help(live ? "Stop (⌘.)" : "Go live (⌘↩)")
        }
    }

    // MARK: Practice, Edit

    @ViewBuilder
    private func secondary(symbol: String?, title: String, help: String, action: @escaping () -> Void) -> some View {
        let label = HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .medium)) }
            Text(title)
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(LightColor.ink)
        .padding(.horizontal, 6)
        .frame(height: Self.height - 8)

        if snapshot {
            Button(action: action) { label }.buttonStyle(SnapshotGlassStyle()).help(help)
        } else {
            Button(action: action) { label }.buttonStyle(.glass).help(help)
        }
    }

    // MARK: …

    @ViewBuilder
    private var more: some View {
        let label = Image(systemName: "ellipsis")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(LightColor.ink)
            .frame(width: Self.height - 16, height: Self.height - 8)
        if snapshot {
            Button {} label: { label }.buttonStyle(SnapshotGlassStyle(circle: true))
        } else {
            Menu { ScriptMenuItems(doc: doc, includeLive: false) } label: { label }
                .menuStyle(.button)
                .buttonStyle(.glass)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More")
        }
    }
}

/// The running clock on Stop. Observes the model here only, so its ticking re-renders nothing else.
private struct ClusterClock: View {
    @ObservedObject private var model = AppModel.shared
    @ObservedObject private var lens = LensState.shared
    var body: some View {
        Text(HaloFormat.timecode(lens.snapshotElapsed ?? model.elapsed))
            .monospacedDigit()
            .contentTransition(.numericText())
    }
}

/// What a script's menus offer (the library row's context menu and the cluster's "…").
struct ScriptMenuItems: View {
    var doc: ScriptDocument
    var includeLive = true
    @ObservedObject private var store = HomeStore.shared

    var body: some View {
        let empty = ScriptStats(doc, wpm: AppModel.shared.deskWPM).isEmpty
        if includeLive {
            Button(store.liveID == doc.id ? "Stop" : "Go live") { HomeView.goLive(doc) }
                .disabled(empty && store.liveID != doc.id)
            Button("Practice on camera") { PracticeSession.shared.start(doc) }  // [Practice]
                .disabled(empty || store.isLive)
        }
        if PracticeLibrary.shared.latest(for: doc.id) != nil {
            Button("Watch last practice") { PracticePlaybackWindow.showLatest(for: doc.id) }
        }
        if includeLive { Button("Edit") { MainNavigation.shared.openEditor(id: doc.id) } }
        Divider()
        Button("Rename") {
            AppModel.shared.selectedID = doc.id
            EditorState.shared.renaming = doc.id
        }
        Button("Duplicate") { AppModel.shared.duplicateDocument(doc.id) }
        Button("Copy text") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(doc.body, forType: .string)
        }
        Divider()
        Button("Delete", role: .destructive) { ScriptActions.delete(doc.id) }
    }
}

/// Snapshots only: a still stand-in for Liquid Glass on `void` (a dim lens of white with a lit top edge and a
/// soft shadow), and the tinted prominent glass for Go live.
private struct SnapshotGlassStyle: ButtonStyle {
    var prominent = false
    var circle = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = Capsule(style: .continuous)
        return configuration.label
            .foregroundStyle(prominent ? Color.white : LightColor.ink)
            .padding(.horizontal, circle ? 8 : 12)
            .padding(.vertical, 4)
            .background {
                ZStack {
                    if prominent {
                        shape.fill(HaloColor.tally)
                        shape.fill(LinearGradient(colors: [Color.white.opacity(0.22), .clear, Color.black.opacity(0.12)],
                                                  startPoint: .top, endPoint: .bottom))
                    } else {
                        shape.fill(Color(white: 0.16).opacity(0.72))
                        shape.fill(LinearGradient(colors: [Color.white.opacity(0.09), Color.white.opacity(0.02)],
                                                  startPoint: .top, endPoint: .bottom))
                    }
                    shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(prominent ? 0.42 : 0.24), Color.white.opacity(0.04),
                                                               Color.white.opacity(prominent ? 0.14 : 0.08)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 1)
                }
                .lightShadow()
            }
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}
