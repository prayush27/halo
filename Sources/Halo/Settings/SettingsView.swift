import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section("Following") {
                Picker("Mode", selection: $model.settings.followMode) {
                    ForEach(FollowMode.allCases) { Text($0.label).tag($0) }
                }
                if model.settings.followMode == .autoScroll {
                    LabeledContent("Speed") {
                        Slider(value: $model.settings.autoScrollWPM, in: 80...220, step: 5)
                        Text("\(Int(model.settings.autoScrollWPM)) wpm").monospacedDigit().frame(width: 64)
                    }
                }
            }
            Section("Look") {
                LabeledContent("Text size") { Slider(value: $model.settings.fontSize, in: 14...44, step: 1) }
                LabeledContent("Width") { Slider(value: $model.settings.width, in: 320...1100, step: 10) }
                Stepper("Visible lines: \(model.settings.visibleLines)", value: $model.settings.visibleLines, in: 1...8)
                LabeledContent("Background") { Slider(value: $model.settings.backgroundOpacity, in: 0.4...1) }
                Toggle("Mirror text (beam-splitter glass)", isOn: $model.settings.mirror)
                Toggle("Show timer", isOn: $model.settings.showTimer)
            }
            Section("Privacy") {
                Toggle("Hide from screen sharing and recordings", isOn: $model.settings.hideFromScreenShare)
                Text("Speech is recognized on this Mac. Halo never uploads your voice or scripts, and has no account.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .padding(.vertical, 8)
    }
}
