/// What the Escape key undoes in the full-screen player.
package enum EscapeAction: String, Equatable, Sendable {
    case cancelRename
    case leaveLoopEditing
    case stopRepeating
    case close
}

/// Picks what Escape undoes first, innermost state first, so one key press never skips a layer.
package enum EscapeOrder {
    package static func action(renaming: Bool, editingLoops: Bool, repeating: Bool) -> EscapeAction {
        if renaming { return .cancelRename }
        if editingLoops { return .leaveLoopEditing }
        if repeating { return .stopRepeating }
        return .close
    }
}
