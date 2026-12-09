private let clerkTestTag = "+clerk_test"

/// Tell whether `email` is a Clerk test address, so analytics can mark the person as a test
/// account. Clerk treats any address whose local part contains `+clerk_test` as one, on any domain.
func isTestAccountEmail(_ email: String) -> Bool {
    guard let at = email.lastIndex(of: "@"), at != email.startIndex else { return false }
    return email[..<at].lowercased().contains(clerkTestTag)
}
