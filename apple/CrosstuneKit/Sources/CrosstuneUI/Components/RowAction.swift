import CrosstuneDesign
import SwiftUI

/// A row's action: its word, glyph, and swipe fill. Every row's swipe actions and the matching
/// menu items draw from these, so a change to one reaches every row that offers it.
struct RowAction {
    let title: String
    let systemImage: String
    let swipeFill: Palette.Token
    /// Shows in red in a menu.
    var isDestructive = false
    /// Asks before it acts, so its swipe action takes no destructive role: with one, SwiftUI
    /// removes the row at once.
    var asksFirst = false

    static let edit = RowAction(
        title: TuneRowActions.edit, systemImage: EditGlyph.systemImage, swipeFill: .neutralFill)
    static let delete = RowAction(
        title: RowActionText.delete, systemImage: "trash", swipeFill: .dangerFillStrong, isDestructive: true,
        asksFirst: true)
    /// Acts without asking: removing a tune from a list loses no data, and adding it back undoes it.
    static let removeFromList = RowAction(
        title: RowActionText.remove, systemImage: "text.badge.xmark", swipeFill: .dangerFillStrong, isDestructive: true)
    /// Acts without asking: the recording stays, unfiled, and filing it again undoes it.
    static let removeFromTune = RowAction(
        title: RecordingRowActions.removeFromTune, systemImage: "folder.badge.minus", swipeFill: .dangerFillStrong,
        isDestructive: true)
    /// Takes a recording off a tune's page, after asking. The recording stays in Recordings.
    static let remove = RowAction(
        title: RowActionText.remove, systemImage: "folder.badge.minus", swipeFill: .dangerFillStrong,
        isDestructive: true, asksFirst: true)
    /// Takes a link off a tune's page, after asking. The link is deleted, so it shows the trash.
    static let removeLink = RowAction(
        title: RowActionText.remove, systemImage: "trash", swipeFill: .dangerFillStrong, isDestructive: true,
        asksFirst: true)
    /// Opens a row's More menu.
    static let more = RowAction(title: BulkActionText.more, systemImage: "ellipsis", swipeFill: .neutralFill)
    static let scans = RowAction(
        title: TuneRowActions.scans, systemImage: TuneRowActions.scansSystemImage, swipeFill: .neutralFill)

    static func archive(archived: Bool) -> RowAction {
        RowAction(
            title: TuneRowActions.archiveLabel(archived: archived),
            systemImage: TuneRowActions.archiveSystemImage(archived: archived), swipeFill: .warningFillStrong)
    }

    /// Pins a recording or link as the one its tune plays first in lists.
    static let playFirst = RowAction(
        title: TuneRowMenuItem.playFirst.label, systemImage: "pin.fill", swipeFill: .accentFill)

    /// Every row action, for tests over all of them.
    static let all: [RowAction] = [
        .edit, .delete, .removeFromList, .removeFromTune, .remove, .removeLink, .more, .scans,
        .archive(archived: false),
        .archive(archived: true), .playFirst,
    ]

    var swipeRole: ButtonRole? { isDestructive && !asksFirst ? .destructive : nil }
    var menuRole: ButtonRole? { isDestructive ? .destructive : nil }
}

/// Words more than one row action shares.
public enum RowActionText {
    public static let delete = "Delete"
    public static let remove = "Remove"
}

/// A row action offered on a swipe: on iOS a full-height block of the swipe row, on the Mac
/// and in the iPad sidebar the system's swipe button. Every swipe action is one of these, so
/// every list changes in one place. With `disabledReason`, it shows disabled.
struct RowSwipeAction {
    let action: RowAction
    var disabledReason: String?
    let perform: @MainActor () -> Void

    init(_ action: RowAction, disabledReason: String? = nil, perform: @escaping @MainActor () -> Void) {
        self.action = action
        self.disabledReason = disabledReason
        self.perform = perform
    }

    /// The action as the iOS swipe row draws it.
    var swipeAction: SwipeAction {
        SwipeAction(
            id: action.title, title: action.title, systemImage: action.systemImage, fill: action.swipeFill,
            disabledReason: disabledReason, perform: perform)
    }
}

/// A row's swipe actions as the system draws them: each glyph over its word on its fill. Only
/// inside `swipeActions`, on the Mac and in the iPad sidebar.
struct SystemSwipeButtons: View {
    let swipes: [RowSwipeAction]

    #if os(iOS)
        @Environment(\.displayScale) private var displayScale
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @Environment(\.legibilityWeight) private var legibilityWeight
    #endif

    var body: some View {
        ForEach(swipes.indices, id: \.self) { index in
            let swipe = swipes[index]
            Button(role: swipe.action.swipeRole, action: swipe.perform) {
                #if os(iOS)
                    // The system shows a swipe action's word only in a tall row, so the glyph and
                    // the word are drawn into one image, which it shows in a row of any height.
                    Label {
                        Text(swipe.action.title)
                    } icon: {
                        Image(
                            uiImage: SwipeActionImage.image(
                                for: swipe.action, scale: displayScale, dynamicTypeSize: dynamicTypeSize,
                                legibilityWeight: legibilityWeight))
                    }
                    .labelStyle(.iconOnly)
                #else
                    Label(swipe.action.title, systemImage: swipe.action.systemImage)
                #endif
            }
            .tint(Palette.color(swipe.action.swipeFill))
            .disabled(swipe.disabledReason != nil)
            // VoiceOver reads the reason, which a swipe action has no room to show.
            .accessibilityHint(swipe.disabledReason ?? "", isEnabled: swipe.disabledReason != nil)
        }
    }
}

/// Collects a row's swipe actions in order, with `if` and `if let` for actions a row offers
/// only sometimes.
@resultBuilder
enum SwipeActionsBuilder {
    static func buildExpression(_ swipe: RowSwipeAction) -> [RowSwipeAction] { [swipe] }
    static func buildBlock(_ parts: [RowSwipeAction]...) -> [RowSwipeAction] { parts.flatMap(\.self) }
    static func buildOptional(_ part: [RowSwipeAction]?) -> [RowSwipeAction] { part ?? [] }
    static func buildEither(first part: [RowSwipeAction]) -> [RowSwipeAction] { part }
    static func buildEither(second part: [RowSwipeAction]) -> [RowSwipeAction] { part }
}

/// A row action as a context menu item. With `disabledReason`, it shows disabled with the
/// reason under its word.
struct RowMenuButton: View {
    let action: RowAction
    var disabledReason: String?
    let perform: @MainActor () -> Void

    init(_ action: RowAction, disabledReason: String? = nil, perform: @escaping @MainActor () -> Void) {
        self.action = action
        self.disabledReason = disabledReason
        self.perform = perform
    }

    var body: some View {
        Button(role: action.menuRole, action: perform) {
            Label {
                Text(action.title)
                if let disabledReason { Text(disabledReason) }
            } icon: {
                Image(systemName: action.systemImage)
            }
        }
        .disabled(disabledReason != nil)
        // The destructive role reddens the word alone; the tint reddens the glyph with it.
        .tint(action.isDestructive ? Palette.dangerFillStrong : nil)
    }
}

#if os(iOS)
    /// A swipe action's glyph over its word, drawn once per action, text size, and weight.
    @MainActor
    private enum SwipeActionImage {
        private struct Key: Hashable {
            let title: String
            let systemImage: String
            let scale: CGFloat
            let dynamicTypeSize: DynamicTypeSize
            let legibilityWeight: LegibilityWeight?
        }

        private static var drawn: [Key: UIImage] = [:]

        /// The widest the word runs. The system draws a swipe button as a circle, or a short
        /// pill, that cuts off an image wider than this.
        private static let wordWidth: CGFloat = 36

        static func image(
            for action: RowAction, scale: CGFloat, dynamicTypeSize: DynamicTypeSize,
            legibilityWeight: LegibilityWeight?
        ) -> UIImage {
            // The system's swipe button keeps its size at every text size, so the image stops
            // growing at the default size, where a glyph and two lines fit the shortest row.
            let size = min(dynamicTypeSize, .large)
            let key = Key(
                title: action.title, systemImage: action.systemImage, scale: scale, dynamicTypeSize: size,
                legibilityWeight: legibilityWeight)
            if let image = drawn[key] { return image }
            let renderer = ImageRenderer(
                content: VStack(spacing: 1) {
                    Image(systemName: action.systemImage)
                        .font(.caption.weight(.semibold))
                    word(action.title)
                        .font(.caption2.weight(.semibold))
                        .frame(width: wordWidth)
                }
                .foregroundStyle(Palette.onStatusStrong)
                .environment(\.dynamicTypeSize, size)
                .environment(\.legibilityWeight, legibilityWeight))
            renderer.scale = scale
            let image = renderer.uiImage?.withRenderingMode(.alwaysTemplate) ?? UIImage()
            drawn[key] = image
            return image
        }

        /// `title` on one line when it fits; else a title of several words on two lines, and a
        /// single word smaller, so no word breaks across lines and none is cut off.
        @ViewBuilder private static func word(_ title: String) -> some View {
            ViewThatFits(in: .horizontal) {
                Text(title)
                Group {
                    if let lines = SwipeActionTitle.lines(title) {
                        // One text across both lines, so both shrink by the same amount.
                        Text(verbatim: "\(lines.first)\n\(lines.second)")
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    } else {
                        Text(title)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            }
        }
    }
#endif

/// How a swipe action's title breaks onto the two lines its button has room for.
enum SwipeActionTitle {
    struct Lines: Equatable {
        let first: String
        let second: String
    }

    /// `title` split at the space that leaves its two lines closest in length, the first line the
    /// shorter on a tie, or nil for a single word, which never breaks.
    nonisolated static func lines(_ title: String) -> Lines? {
        let words = title.split(separator: " ")
        guard words.count > 1 else { return nil }
        let splits = (1..<words.count).map { index in
            Lines(first: words[..<index].joined(separator: " "), second: words[index...].joined(separator: " "))
        }
        return splits.min { max($0.first.count, $0.second.count) < max($1.first.count, $1.second.count) }
    }
}
