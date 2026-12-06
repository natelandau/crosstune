/// The `matchedGeometryEffect` ids the walkthrough's pages share in their card namespace.
enum WalkthroughGeometryID {
    /// The sample tune list, carried from the opening page to the filters.
    static let list = "list"
    /// The followed tune's card, from the end of the filters to the practice page.
    static let card = "card"

    /// The card's id for a drawn card fill, or an id no other page uses until the fill is
    /// measured. An unmeasured fill has no frame yet, and joining the card's group then pulls the
    /// arriving card through a frame the size of the window.
    static func card(isMeasured: Bool) -> String {
        isMeasured ? card : "card.unmeasured"
    }
}
