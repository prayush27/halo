import AVFoundation
import AppKit
import SwiftUI
import HaloCore

// The library column (DESIGN-v4 "Home"): script titles and durations, nothing else. Hover is a 5% fill, the
// selection an 8% fill lit along its top edge by the rim. The selected script carries its practice takes as a
// small film strip of real first frames.

/// One script in the library.
struct LibraryRow: View {
    var title: String
    var duration: String
    var selected: Bool
    var live = false
    /// The script's practice takes, newest first. Shown only while selected.
    var takes: [PracticeTake] = []

    @State private var hover = false

    static let height: CGFloat = 36
    /// Text inset inside the row.
    static let inset: CGFloat = 12
    static let radius: CGFloat = 8

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title.isEmpty ? "Untitled" : title)
                    .font(LightType.rowTitle)
                    .foregroundStyle(title.isEmpty ? LightColor.ink3 : (selected ? LightColor.ink : LightColor.ink.opacity(0.8)))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if live { TallyDot().alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 } }
                Text(duration)
                    .font(LightType.secondary)
                    .monospacedDigit()
                    .foregroundStyle(LightColor.ink2)
            }
            .frame(height: Self.height)
            if selected && !takes.isEmpty {
                FilmStrip(takes: takes)
                    .padding(.bottom, 12)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: -4)).animation(HaloMotion.content),
                                            removal: .opacity.animation(.easeOut(duration: 0.12))))
            }
        }
        .padding(.horizontal, Self.inset)
        .background {
            shape.fill(Color.white.opacity(selected ? 0.08 : (hover ? 0.05 : 0)))
                .overlay {
                    if selected {
                        // The rim: one highlight along the top edge, fading down the sides.
                        shape.strokeBorder(LinearGradient(colors: [LightColor.rim, .clear], startPoint: .top,
                                                          endPoint: UnitPoint(x: 0.5, y: 0.5)), lineWidth: 1)
                    }
                }
        }
        .contentShape(shape)
        .onHover { h in withAnimation(HaloMotion.hover) { hover = h } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

/// The plain "New script" button at the top of the library.
struct NewScriptButton: View {
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                Text("New script").font(LightType.body)
            }
            .foregroundStyle(hover ? LightColor.ink : LightColor.ink2)
            .padding(.horizontal, LibraryRow.inset)
            .frame(maxWidth: .infinity, minHeight: LibraryRow.height, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(HaloMotion.hover) { hover = h } }
        .help("New script (⌘N)")
    }
}

// MARK: - Film strip

/// The selected script's practice takes: the first frame of each (16:10, 6 pt continuous corners) with its date
/// under it. Click one to watch it.
struct FilmStrip: View {
    var takes: [PracticeTake]

    static let thumb = CGSize(width: 64, height: 40)
    static let spacing: CGFloat = 10

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: Self.spacing) {
                ForEach(takes) { take in
                    TakeThumb(take: take)
                }
            }
        }
        .scrollIndicators(.never)
        .scrollDisabled(takes.count <= 3)
        .accessibilityLabel("Practice takes")
    }
}

private struct TakeThumb: View {
    var take: PracticeTake
    @ObservedObject private var thumbs = TakeThumbnails.shared
    @State private var hover = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Button { PracticePlaybackWindow.show(take) } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    shape.fill(Color.white.opacity(0.06))
                    if let img = thumbs.images[take.id] {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .transition(.opacity)
                    }
                }
                .frame(width: FilmStrip.thumb.width, height: FilmStrip.thumb.height)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color.white.opacity(hover ? 0.28 : 0.08), lineWidth: 1))
                .brightness(hover ? 0.06 : 0)
                Text(ScriptSummary.relative(take.date))
                    .font(LightType.secondary)
                    .foregroundStyle(hover ? LightColor.ink2 : LightColor.ink3)
                    .lineLimit(1)
                    .frame(width: FilmStrip.thumb.width, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(HaloMotion.hover) { hover = h } }
        .help("Watch this practice")
        .accessibilityLabel("Practice from \(ScriptSummary.relative(take.date))")
        .contextMenu {
            Button("Watch") { PracticePlaybackWindow.show(take) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([take.movieURL]) }
            Divider()
            Button("Move to Trash", role: .destructive) { PracticeLibrary.shared.delete(take) }
        }
        .task(id: take.id) { await thumbs.load(take) }
        .animation(.easeOut(duration: 0.2), value: thumbs.images[take.id] != nil)
    }
}

/// First frames of practice movies, made once each (AVAssetImageGenerator, off the main thread) and kept.
@MainActor
final class TakeThumbnails: ObservableObject {
    static let shared = TakeThumbnails()

    @Published private(set) var images: [UUID: NSImage] = [:]
    private var loading: Set<UUID> = []

    func load(_ take: PracticeTake) async {
        guard images[take.id] == nil, !loading.contains(take.id), take.movieExists else { return }
        loading.insert(take.id)
        defer { loading.remove(take.id) }
        guard let cg = await Self.firstFrame(take.movieURL) else { return }
        images[take.id] = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    /// Snapshots: use this picture for a take.
    func set(_ image: NSImage, for id: UUID) { images[id] = image }

    nonisolated private static func firstFrame(_ url: URL) async -> CGImage? {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        // 2× the thumbnail, 16:10.
        gen.maximumSize = CGSize(width: 256, height: 160)
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
        return try? await gen.image(at: .zero).image
    }
}
