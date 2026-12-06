#if os(iOS)
    import CrosstuneDesign
    import CrosstuneStore
    import SwiftUI

    /// A sample tune as the catalog's `TuneRow` draws it. As the card, the row takes the card's fill
    /// and room, so the list row can grow into it.
    struct SampleTuneRow: View {
        let tune: SampleTune
        var isCard = false

        @Environment(\.spacing) private var spacing

        var body: some View {
            // No instruments, so the row names no tuning, as the walkthrough's rows show none.
            TuneRow(
                tune: Tune(id: tune.name, title: tune.name, key: tune.key, modes: [tune.mode]),
                userTune: UserTune(id: tune.name, tuneID: tune.name, status: tune.status), instruments: []
            )
            .padding(.vertical, isCard ? spacing(22) : spacing.rowInset)
            .padding(.horizontal, isCard ? spacing(20) : spacing(4))
            .background {
                RoundedRectangle(cornerRadius: WalkthroughLayout.cardCornerRadius)
                    .fill(Palette.surface)
                    .opacity(isCard ? 1 : 0)
            }
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Palette.border)
                    .frame(height: 1)
                    .opacity(isCard ? 0 : 1)
            }
        }
    }
#endif
