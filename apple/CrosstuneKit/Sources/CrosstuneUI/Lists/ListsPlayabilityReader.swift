import CrosstuneAuth
import CrosstuneCommands
import CrosstuneStore
import SwiftUI

extension EnvironmentValues {
    /// What each list would play now, by list id, read once for every view under the view that
    /// set it. Nil where nothing above has read it.
    @Entry var listPlayability: [String: PlaylistReport]?
}

extension View {
    /// Keeps `reports` current with what each list would play now, so a screen that lists lists
    /// offers Play only for a list with a tune that plays. Use it on any screen that starts a list.
    /// Under ``sharesListPlayability()`` it takes the shared reports rather than reading them again.
    func readsListPlayability(into reports: Binding<[String: PlaylistReport]>) -> some View {
        modifier(ListsPlayabilityReader(reports: reports))
    }

    /// Reads what each list would play now once, for every view under this one, through
    /// `listPlayability`. Use it where more than one view under one window offers Play for lists.
    func sharesListPlayability() -> some View {
        modifier(SharedListsPlayability())
    }
}

private struct SharedListsPlayability: ViewModifier {
    @State private var reports: [String: PlaylistReport] = [:]

    func body(content: Content) -> some View {
        content
            .environment(\.listPlayability, reports)
            // Outside the environment it sets, so this reader reads the lists itself.
            .readsListPlayability(into: $reports)
    }
}

/// Takes the shared reports where a view above has read them, and otherwise reads them.
private struct ListsPlayabilityReader: ViewModifier {
    @Binding var reports: [String: PlaylistReport]

    @Environment(\.listPlayability) private var shared

    @ViewBuilder func body(content: Content) -> some View {
        if let shared {
            content.onChange(of: shared, initial: true) { reports = shared }
        } else {
            content.modifier(ListsPlayabilityQuery(reports: $reports))
        }
    }
}

/// Reads every list's tunes and the settings and device state that decide what plays, and
/// rebuilds the reports only when one of them changes, since it walks every entry of every list.
private struct ListsPlayabilityQuery: ViewModifier {
    @Binding var reports: [String: PlaylistReport]

    @Environment(\.store) private var store
    @Environment(\.plan) private var plan
    @Environment(PlayerModel.self) private var player: PlayerModel?
    @Environment(PlaybackQueue.self) private var playbackQueue: PlaybackQueue?
    @Environment(AccountSession.self) private var session: AccountSession?
    @Environment(RecorderHost.self) private var recorders: RecorderHost?
    @State private var playable: LiveQuery<ListsPlayability.Snapshot?>?

    private struct Inputs: Equatable {
        var snapshot: ListsPlayability.Snapshot?
        var canStart: Bool
        var playsFullSongs: Bool
        var online: Bool
        var playing: PlayingRecordings
    }

    private var inputs: Inputs {
        Inputs(
            snapshot: playable?.value ?? nil,
            canStart: playbackQueue != nil && !(recorders?.isCapturing ?? false)
                && player?.awaitsAppleMusicAccess != true,
            playsFullSongs: player?.playsFullAppleMusicSongs ?? false,
            online: session?.hasNetwork ?? true,
            playing: plan.playing)
    }

    func body(content: Content) -> some View {
        content
            .task(id: store.map(ObjectIdentifier.init)) {
                guard let store else { return }
                let settingsRow = settingsID(clerkUserID: store.userID)
                playable = LiveQuery(store, initial: nil) { db in
                    try ListsPlayability.Snapshot.fetch(db, settingsID: settingsRow)
                }
            }
            .onChange(of: inputs, initial: true) { _, inputs in
                reports = ListsPlayability.reports(
                    inputs.snapshot, canStart: inputs.canStart, playsFullSongs: inputs.playsFullSongs,
                    online: inputs.online, playing: inputs.playing)
            }
    }
}
