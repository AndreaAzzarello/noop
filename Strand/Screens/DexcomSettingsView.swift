#if os(iOS)
import SwiftUI
import StrandDesign

/// fork: Settings > Features > Dexcom glucose. Links a Dexcom Share publisher account, picks how the Today card
/// shows glucose, and unlinks. Credentials go to the Keychain only once Dexcom accepts them.
struct DexcomSettingsView: View {

    @ObservedObject private var store = DexcomGlucoseStore.shared

    // fork-perf: each wakes this view only for its own key (see ScopedAppStorage.swift).
    @ScopedAppStorage(DexcomPrefs.enabledKey) private var enabled = false
    @ScopedAppStorage(DexcomPrefs.authBlockedKey) private var authBlocked = false
    @ScopedAppStorage(DexcomPrefs.nightCardKey) private var nightCard = true
    @ScopedAppStorage(DexcomPrefs.unitKey) private var unitRaw = GlucoseUnit.mgdl.rawValue
    @ScopedAppStorage(DexcomPrefs.targetLowKey) private var targetLow = DexcomPrefs.defaultTargetLow
    @ScopedAppStorage(DexcomPrefs.targetHighKey) private var targetHigh = DexcomPrefs.defaultTargetHigh

    @State private var username = ""
    @State private var password = ""
    @State private var region = DexcomPrefs.region()
    @State private var linking = false
    @State private var linkError: DexcomShareError?
    @State private var confirmUnlink = false

    private var unit: GlucoseUnit { GlucoseUnit(rawValue: unitRaw) ?? .mgdl }
    /// Linked and not refused: the account form is hidden and the display settings are shown.
    private var linkedAndWorking: Bool { store.isLinked && !authBlocked }

    var body: some View {
        let _ = ForkBgBodies.note("DexcomSettingsView") // fork-perf: TEMP
        ScreenScaffold(title: LocalizedStringKey(String(localized: "Dexcom glucose", table: "Fork"))) {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionSpacing) {
                noticeCard
                accountCard
                if store.isLinked {
                    displayCard
                    unlinkButton
                }
            }
        }
        .onAppear {
            if username.isEmpty, let stored = store.storedUsername() { username = stored }
        }
        .confirmationDialog(unlinkTitle, isPresented: $confirmUnlink, titleVisibility: .visible) {
            Button(role: .destructive) {
                store.unlink()
                username = ""
                password = ""
            } label: {
                Text("Unlink", tableName: "Fork")
            }
        } message: {
            Text("NOOP forgets the credentials, deletes the readings saved on this device, and removes the glucose card from Today.", tableName: "Fork")
        }
    }

    private var unlinkTitle: String { String(localized: "Unlink the Dexcom account?", table: "Fork") }

    // MARK: Notice

    private var noticeCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                Label {
                    Text("Unofficial and informational only", tableName: "Fork")
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(StrandPalette.statusWarning)
                        .accessibilityHidden(true)
                }
                caption("NOOP reads your glucose through Dexcom Share, the service behind the Dexcom Follow app. It is not a Dexcom product and is not for treatment decisions: always confirm in the Dexcom app.")
                caption("Dexcom Share must be on with at least one active follower. Sign in with the Dexcom account of the person wearing the sensor (the publisher), not a follower's account.")
                caption("This feature goes online: it talks to Dexcom's servers, and only while the app is open. Your username and password stay in this device's Keychain. Readings are kept for 90 days in a file on this device only, excluded from backups and deleted when you unlink, and are never written to Apple Health.")
            }
        }
    }

    // MARK: Account

    private var accountCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                overline("Account")
                if linkedAndWorking {
                    HStack {
                        Label {
                            Text("Linked", tableName: "Fork")
                                .font(StrandFont.body)
                                .foregroundStyle(StrandPalette.textPrimary)
                        } icon: {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(StrandPalette.statusPositive)
                                .accessibilityHidden(true)
                        }
                        Spacer(minLength: NoopMetrics.space2)
                        Text(verbatim: Self.regionName(DexcomPrefs.region()))
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                } else {
                    if authBlocked {
                        // The same funnel as the Today card, so the two screens cannot name different causes.
                        message(GlucoseTodayCard.message(for: store.status(at: Date())))
                    }
                    linkForm
                }
            }
        }
    }

    private var linkForm: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            TextField(text: $username) { Text("Username", tableName: "Fork") }
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(StrandFont.body)
                .textFieldStyle(.roundedBorder)
            SecureField(text: $password) { Text("Password", tableName: "Fork") }
                .textContentType(.password)
                .font(StrandFont.body)
                .textFieldStyle(.roundedBorder)
            Picker(selection: $region) {
                ForEach(DexcomRegion.allCases, id: \.self) { r in
                    Text(verbatim: Self.regionName(r)).tag(r)
                }
            } label: {
                Text("Region", tableName: "Fork")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            .pickerStyle(.menu)
            .tint(StrandPalette.accent)

            Button(action: link) {
                HStack(spacing: NoopMetrics.space2) {
                    if linking { ProgressView().controlSize(.small) }
                    Text("Link", tableName: "Fork")
                        .font(StrandFont.headline)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(StrandPalette.accent)
            .disabled(linking || username.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)

            if let linkError { message(Self.linkMessage(linkError)) }
        }
    }

    /// One login attempt per tap, never repeated by itself.
    private func link() {
        guard !linking else { return }
        linking = true
        linkError = nil
        let (u, p, r) = (username, password, region)
        Task {
            let error = await store.link(username: u, password: p, region: r)
            linking = false
            linkError = error
            if error == nil { password = "" }
        }
    }

    // MARK: Display

    private var displayCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                overline("Display")
                Toggle(isOn: $enabled) {
                    Text("Show on Today", tableName: "Fork")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)

                Toggle(isOn: $nightCard) {
                    Text("Show last night on Today", tableName: "Fork")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                .disabled(!enabled)
                caption("A card under the glucose card with last night's time in range, lowest and highest reading and variability.")

                Picker(selection: $unitRaw) {
                    ForEach(GlucoseUnit.allCases, id: \.self) { u in
                        Text(verbatim: u.symbol).tag(u.rawValue)
                    }
                } label: {
                    Text("Unit", tableName: "Fork")
                }
                .pickerStyle(.segmented)

                Stepper(value: lowBinding, in: DexcomPrefs.targetLowRange, step: DexcomPrefs.targetStep) {
                    targetRow(String(localized: "Target low", table: "Fork"), value: lowBinding.wrappedValue)
                }
                Stepper(value: highBinding, in: DexcomPrefs.targetHighRange, step: DexcomPrefs.targetStep) {
                    targetRow(String(localized: "Target high", table: "Fork"), value: highBinding.wrappedValue)
                }
                caption("The target range shades the chart and colours readings below it and above it.")
            }
        }
    }

    /// Bounds always valid: inside their own ranges and low below high (the ranges do not overlap today).
    private var lowBinding: Binding<Int> {
        Binding(get: { DexcomPrefs.clampedTargets(low: targetLow, high: targetHigh).lowerBound },
                set: { targetLow = DexcomPrefs.clampedTargets(low: $0, high: targetHigh).lowerBound })
    }

    private var highBinding: Binding<Int> {
        Binding(get: { DexcomPrefs.clampedTargets(low: targetLow, high: targetHigh).upperBound },
                set: { targetHigh = DexcomPrefs.clampedTargets(low: targetLow, high: $0).upperBound })
    }

    private func targetRow(_ title: String, value: Int) -> some View {
        HStack {
            Text(verbatim: title)
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textPrimary)
            Spacer(minLength: NoopMetrics.space2)
            Text(verbatim: "\(unit.format(value)) \(unit.symbol)")
                .font(StrandFont.bodyNumber)
                .foregroundStyle(StrandPalette.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var unlinkButton: some View {
        Button(role: .destructive) { confirmUnlink = true } label: {
            Text("Unlink", tableName: "Fork")
                .font(StrandFont.headline)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(StrandPalette.statusCritical)
    }

    // MARK: Pieces

    private func overline(_ key: String.LocalizationValue) -> some View {
        let title = String(localized: key, table: "Fork")
        return Text(verbatim: title)
            .textCase(.uppercase)
            .font(StrandFont.overline).tracking(1.6)
            .foregroundStyle(StrandPalette.textTertiary)
    }

    private func caption(_ key: String.LocalizationValue) -> some View {
        let text = String(localized: key, table: "Fork")
        return Text(verbatim: text)
            .font(StrandFont.caption)
            .foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func message(_ text: String?) -> some View {
        Text(verbatim: text ?? "")
            .font(StrandFont.footnote)
            .foregroundStyle(StrandPalette.statusWarning)
            .fixedSize(horizontal: false, vertical: true)
    }

    static func regionName(_ region: DexcomRegion) -> String {
        switch region {
        case .us: return String(localized: "United States", table: "Fork", comment: "Dexcom Share region.")
        case .ous: return String(localized: "Outside the US", table: "Fork", comment: "Dexcom Share region: every country except the US and Japan, Europe included.")
        case .jp: return String(localized: "Japan", table: "Fork", comment: "Dexcom Share region.")
        }
    }

    static func linkMessage(_ error: DexcomShareError) -> String {
        switch error {
        case .invalidCredentials:
            return String(localized: "Dexcom did not accept these credentials. Check the username, the password and the region.", table: "Fork")
        case .accountLocked:
            return String(localized: "Too many sign-in attempts. Try again later from Settings.", table: "Fork")
        case .offline, .timeout:
            return String(localized: "Network unavailable.", table: "Fork")
        case .sessionExpired, .server, .malformed, .noReadings:
            return String(localized: "Dexcom service unavailable.", table: "Fork")
        }
    }
}
#endif
