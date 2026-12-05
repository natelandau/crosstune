import CrosstuneDesign
import CrosstuneStore
import SwiftUI

/// The Account page's Plan group: which plan the account is on, as a row that opens the Plan
/// sheet, and its storage against the plan's quota. A free account's row counts its recordings.
/// Nothing shows while the plan is unknown.
struct PlanSection: View {
    let plan: Plan
    let playing: PlayingRecordings
    let storage: StorageUsage?
    /// Whether the plan belongs to a device with no account, whose row names no count.
    var isDevice = false

    @Environment(\.premium) private var premium

    /// What VoiceOver adds to the plan row, which opens the plan rather than changing it here.
    nonisolated static let hint = PlanText.seePlan

    /// Opens the Plan sheet, which shows purchase options to a free account and confirms a Premium one.
    static func open(_ premium: PremiumPresenter?) {
        premium?.present(.plan, from: .planGroup)
    }

    var body: some View {
        #if os(macOS)
            if let name = PlanText.name(plan) {
                MacFormSection(PlanText.group) {
                    planRow(name)
                    if let storage {
                        StorageMeter(storage: storage)
                    }
                }
            }
        #else
            phoneBody
        #endif
    }

    #if os(macOS)
        /// Starts each sentence of `text` on its own line, so a string the web shares needs no
        /// line break of its own.
        private static func sentencePerLine(_ text: String) -> String {
            var sentences: [String] = []
            // The system finds the sentences, so a period inside a number or a size ends none.
            text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, _ in
                if let sentence { sentences.append(sentence.trimmingCharacters(in: .whitespaces)) }
            }
            return sentences.joined(separator: "\n")
        }
    #else
        @ViewBuilder private var phoneBody: some View {
            if let name = PlanText.name(plan) {
                Section {
                    planRow(name)
                    if let storage {
                        StorageMeter(storage: storage)
                    }
                } header: {
                    SettingsHelp(
                        plan.recordingLimit.map { PlanText.freeHelp($0, isDevice: isDevice) }, title: PlanText.group)
                }
            }
        }
    #endif

    private func openPlan() {
        Self.open(premium)
    }

    private func planRow(_ name: String) -> some View {
        let detail = PlanText.detail(plan, playing: playing, isDevice: isDevice, now: .now)
        #if os(macOS)
            return MacSettingsLinkRow(value: detail, hint: Self.hint, action: openPlan) {
                if plan.kind == .premium {
                    Badge(name, kind: .brand)
                } else {
                    Text(name)
                }
                if let limit = plan.recordingLimit {
                    let help = PlanText.freeHelp(limit, isDevice: isDevice)
                    Text(Self.sentencePerLine(help))
                        .accessibilityLabel(help)
                }
            }
        #else
            return SettingsFieldRow(title: name, value: detail ?? "", hint: Self.hint) { Self.open(premium) }
        #endif
    }
}
