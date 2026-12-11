import SwiftUI
import StrandDesign

/// The choices that shape the auto-detect confirmation gate (`AutoWorkoutMotionGate`): the sensitivity level (G20),
/// the shortest workout it will suggest and whether movement is required. Shown under the "Auto-detect workouts"
/// switch, only while it is on. Reuses existing localized labels; design tokens only.
struct AutoWorkoutGateSettingsRows: View {
    var enabled: Bool

    @AppStorage(AutoWorkoutMotionGate.minMinutesKey) private var minMinutes = AutoWorkoutMotionGate.defaultMinMinutes
    @AppStorage(AutoWorkoutMotionGate.requireMotionKey) private var requireMotion = true
    @AppStorage(AutoWorkoutMotionGate.sensitivityKey) private var sensitivityRaw = AutoWorkoutMotionGate.Sensitivity.medium.rawValue
    @Environment(\.dynamicTypeSize) private var typeSize

    private var sensitivity: AutoWorkoutMotionGate.Sensitivity {
        AutoWorkoutMotionGate.Sensitivity(rawValue: sensitivityRaw) ?? .medium
    }

    /// The minimum length the detector will really ask, from the same resolver the scan uses.
    private var resolvedMinutes: Int {
        AutoWorkoutMotionGate.Settings.resolve(sensitivity: sensitivity, pickerMinutes: minMinutes,
                                               requireMotion: requireMotion).minMinutes
    }

    private func name(_ level: AutoWorkoutMotionGate.Sensitivity) -> String {
        switch level {
        case .low: return String(localized: "autoDetect.sensitivity.low", table: "Fork")
        case .medium: return String(localized: "autoDetect.sensitivity.medium", table: "Fork")
        case .high: return String(localized: "autoDetect.sensitivity.high", table: "Fork")
        }
    }

    private var help: String {
        switch sensitivity {
        case .low: return String(localized: "autoDetect.sensitivity.help.low", table: "Fork")
        case .medium: return String(localized: "autoDetect.sensitivity.help.medium", table: "Fork")
        case .high: return String(localized: "autoDetect.sensitivity.help.high", table: "Fork")
        }
    }

    /// Label and control side by side, stacked once Dynamic Type reaches the accessibility sizes.
    /// `combined` reads label and value as one VoiceOver element (for a row whose control is plain text).
    @ViewBuilder
    private func row<Control: View>(_ title: String, combined: Bool = false,
                                    @ViewBuilder control: () -> Control) -> some View {
        let label = Text(title)
            .font(StrandFont.subhead)
            .foregroundStyle(StrandPalette.textPrimary)
        if combined {
            layout(label, control()).accessibilityElement(children: .combine)
        } else {
            layout(label, control())
        }
    }

    @ViewBuilder
    private func layout<Label: View, Control: View>(_ label: Label, _ control: Control) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: NoopMetrics.space2) { label; control }
        } else {
            HStack { label; Spacer(minLength: NoopMetrics.space3); control }
        }
    }

    var body: some View {
        if enabled {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                let sensitivityTitle = String(localized: "autoDetect.sensitivity.title", table: "Fork")
                row(sensitivityTitle) {
                    Picker(sensitivityTitle, selection: $sensitivityRaw) {
                        ForEach(AutoWorkoutMotionGate.Sensitivity.allCases, id: \.rawValue) { level in
                            Text(name(level)).tag(level.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : 240)
                }
                Text(help)
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                row(String(localized: "Duration"), combined: sensitivity != .medium) {
                    if sensitivity == .medium {
                        Picker("Duration", selection: $minMinutes) {
                            ForEach(AutoWorkoutMotionGate.durationChoices, id: \.self) { minutes in
                                Text("\(minutes) min").tag(minutes)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : 220)
                    } else {
                        // Low and High own the length; the picker's own choice stays stored for Medium.
                        Text(String(localized: "\(resolvedMinutes) min", table: "Fork"))
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .accessibilityHint(String(localized: "autoDetect.sensitivity.durationValue", table: "Fork"))
                    }
                }

                Toggle(isOn: $requireMotion) {
                    Text("Movement")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
            }
        }
    }
}
