import AppKit
import AVFoundation
import SwiftUI
import HaloCore

@MainActor
enum OnboardingWindow {
    private static var window: NSWindow?
    static let doneKey = "halo.onboarding.done"
    static var isDone: Bool { UserDefaults.standard.bool(forKey: doneKey) }

    static func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 460),
                             styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.appearance = NSAppearance(named: .darkAqua)
            w.backgroundColor = .black
            w.contentView = NSHostingView(rootView: OnboardingView { close() }.environmentObject(AppModel.shared))
            w.center()
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    static func close() {
        UserDefaults.standard.set(true, forKey: doneKey)
        window?.close()
    }
}

struct OnboardingView: View {
    @EnvironmentObject var model: AppModel
    var finish: () -> Void
    @State private var step = 0
    @State private var mic: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .audio)

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch step {
                case 0: welcome.transition(slide)
                case 1: microphone.transition(slide)
                default: tryIt.transition(slide)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack {
                if step > 0 {
                    Button("Back") { go(step - 1) }.buttonStyle(.plain).foregroundStyle(HaloPalette.inkSecondary)
                } else {
                    Button("Skip") { finish() }.buttonStyle(.plain).foregroundStyle(HaloPalette.inkTertiary)
                }
                Spacer()
                HStack(spacing: 7) {
                    ForEach(0..<3) { i in
                        Capsule().fill(i == step ? HaloPalette.accent : Color.white.opacity(0.2))
                            .frame(width: i == step ? 18 : 6, height: 6)
                    }
                }
                Spacer()
                if step < 2 {
                    Button { go(step + 1) } label: { Text("Continue").frame(minWidth: 70) }
                        .buttonStyle(PillButtonStyle(prominent: true))
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Not now") { finish() }.buttonStyle(.plain).foregroundStyle(HaloPalette.inkSecondary)
                }
            }
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .padding(.horizontal, 28).padding(.bottom, 22)
        }
        .frame(width: 560, height: 460)
        .background(
            ZStack {
                Color.black
                RadialGradient(colors: [HaloPalette.accent.opacity(0.12), .clear], center: .top, startRadius: 0, endRadius: 380)
            }
            .ignoresSafeArea())
        .environment(\.colorScheme, .dark)
    }

    private var slide: AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .offset(x: 30)), removal: .opacity.combined(with: .offset(x: -30)))
    }

    private func go(_ s: Int) { withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { step = s } }

    // MARK: Steps

    private var welcome: some View {
        VStack(spacing: 18) {
            HaloMark(size: 132)
            VStack(spacing: 8) {
                Text("Meet Halo").font(.system(size: 30, weight: .bold, design: .rounded))
                Text("A teleprompter that lives under your camera,\nso reading looks like eye contact.")
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .multilineTextAlignment(.center).foregroundStyle(HaloPalette.inkSecondary)
            }
            HStack(spacing: 22) {
                Feature(symbol: "waveform", text: "Follows your voice")
                Feature(symbol: "eye.slash", text: "Hidden from most\nscreen shares")
                Feature(symbol: "gift", text: "Free, no account")
            }
            .padding(.top, 6)
        }
        .padding(.top, 30)
    }

    private var microphone: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().stroke(HaloPalette.accent.opacity(0.8), lineWidth: 5).frame(width: 84, height: 84)
                    .shadow(color: HaloPalette.accent.opacity(0.7), radius: 10)
                Image(systemName: "mic.fill").font(.system(size: 30, weight: .semibold)).foregroundStyle(.white)
            }
            .padding(.top, 34)
            Text("Halo listens to keep your place").font(.system(size: 24, weight: .bold, design: .rounded))
            VStack(alignment: .leading, spacing: 10) {
                Bullet(symbol: "lock.fill", text: "Speech is recognized on this Mac. Your voice and your scripts never leave it.")
                Bullet(symbol: "mic.badge.xmark", text: "The mic is on only while the prompter is open. Pause any time.")
                Bullet(symbol: "hand.point.up.left.fill", text: "Rather not? Steady scroll and manual mode work without it.")
            }
            .frame(maxWidth: 400)
            micButton.padding(.top, 4)
        }
    }

    @ViewBuilder private var micButton: some View {
        switch mic {
        case .authorized:
            Label("Microphone allowed", systemImage: "checkmark.circle.fill")
                .font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(HaloPalette.mint)
        case .denied, .restricted:
            Button("Open Privacy Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
            }
            .buttonStyle(PillButtonStyle(prominent: false))
        default:
            Button {
                AVCaptureDevice.requestAccess(for: .audio) { _ in
                    DispatchQueue.main.async { mic = AVCaptureDevice.authorizationStatus(for: .audio) }
                }
            } label: { Label("Allow Microphone", systemImage: "mic.fill") }
            .buttonStyle(PillButtonStyle(prominent: false))
        }
    }

    private var tryIt: some View {
        VStack(spacing: 18) {
            Text("Give it a try").font(.system(size: 26, weight: .bold, design: .rounded)).padding(.top, 34)
            Text("Halo drops down from the top of your screen. Read the welcome\nscript out loud and watch it follow along.")
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .multilineTextAlignment(.center).foregroundStyle(HaloPalette.inkSecondary)
            AnimatedPreview(width: 440)
            Button {
                finish()
                model.start(ScriptDocument.welcome)
            } label: { Label("Start the welcome script", systemImage: "play.fill") }
            .buttonStyle(PillButtonStyle(prominent: true))
        }
    }
}

private struct Feature: View {
    var symbol: String
    var text: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(HaloPalette.accent)
                .frame(width: 42, height: 42).background(Circle().fill(.white.opacity(0.07)))
            Text(text).font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(HaloPalette.inkSecondary)
                .multilineTextAlignment(.center).fixedSize()
        }
        .frame(width: 120)
    }
}

private struct Bullet: View {
    var symbol: String
    var text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(HaloPalette.accent).frame(width: 18)
            Text(text).foregroundStyle(HaloPalette.ink.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 13.5, weight: .medium, design: .rounded))
    }
}

struct PillButtonStyle: ButtonStyle {
    var prominent: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .foregroundStyle(prominent ? Color.black : Color.white)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(Capsule().fill(prominent ? HaloPalette.accent : Color.white.opacity(0.12)))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

/// A self-playing prompter preview (sample text, advancing at a natural pace). Used in onboarding and settings.
struct AnimatedPreview: View {
    var width: CGFloat
    var settings: HaloSettings = .default
    var notch = CGSize(width: 150, height: 26)
    @State private var position = 0
    @State private var timer = Timer.publish(every: 0.38, on: .main, in: .common).autoconnect()

    var body: some View {
        var s = settings
        s.width = max(s.width, 300)
        let metrics = PrompterMetrics(settings: s, notch: notch, floating: false)
        var content = PrompterContent.sample(position: position)
        content.level = Float(0.25 + 0.2 * sin(Double(position)))
        let scale = min(1, width / metrics.panelSize.width)
        return ZStack(alignment: .top) {
            // A slice of "screen" so the prompter has something to hang from.
            LinearGradient(colors: [Color(red: 0.16, green: 0.18, blue: 0.26), Color(red: 0.09, green: 0.10, blue: 0.14)],
                           startPoint: .top, endPoint: .bottom)
            Rectangle().fill(Color.black.opacity(0.35)).frame(height: notch.height)
            PrompterSurface(content: content, metrics: metrics, expanded: true)
                .scaleEffect(scale, anchor: .top)
                .frame(width: metrics.panelSize.width * scale, height: metrics.panelSize.height * scale, alignment: .top)
        }
        .frame(width: width, height: metrics.panelSize.height * scale + 18)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.08)))
        .onReceive(timer) { _ in
            let n = TextNormalizer.tokenize(PrompterContent.sampleBody).count
            position = position >= n + 4 ? 0 : position + 1
        }
    }
}
