#if os(iOS)
    /// Where a group's swipe rows sit, which sets how far their blocks reach.
    package enum SwipeRowPlacement {
        /// A list's item rows, with the list item insets: the blocks fill the insets too.
        case listItem
        /// Rows in a stack that pad their own content: the blocks fill the row.
        case stack
    }
#endif
