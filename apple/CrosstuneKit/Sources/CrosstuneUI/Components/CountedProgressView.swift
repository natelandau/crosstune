import CrosstuneDesign
import SwiftUI

/// How much of a long piece of work is done, such as the files of an export or the links of a list.
struct CountedProgress: Equatable, Sendable {
    var done: Int
    var total: Int
}

/// The progress of a long piece of work, with the step under way once it is known. With `progress`
/// the bar fills as parts finish; without it, the view shows only that the work is under way.
struct CountedProgressView: View {
    let text: String?
    var progress: CountedProgress?

    var body: some View {
        // A nil value draws the indeterminate style, so the view keeps its identity once the
        // count is known.
        ProgressView(value: progress.map { Double($0.done) }, total: Double(progress?.total ?? 1)) { label }
            #if os(macOS)
                .progressViewStyle(.linear)
            #endif
    }

    @ViewBuilder private var label: some View {
        if let text {
            #if os(macOS)
                Text(text)
                    .font(MacStyle.secondary)
                    .foregroundStyle(Palette.textSecondary)
                    .monospacedDigit()
            #else
                Text(text)
            #endif
        }
    }
}
