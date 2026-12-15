#if os(macOS)
    import AppKit
    import Testing

    /// Has SwiftUI build every window's accessibility elements, which it does only while assistive
    /// technology asks. Call the returned closure to stop.
    @MainActor
    func buildAccessibilityElements() -> () -> Void {
        // The setter is reached by selector, as AppKit offers no other way to set this.
        let setAttribute = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        let enhanced = "AXEnhancedUserInterface"
        NSApplication.shared.perform(setAttribute, with: NSNumber(value: true), with: enhanced)
        return { NSApplication.shared.perform(setAttribute, with: NSNumber(value: false), with: enhanced) }
    }

    /// The first accessibility element under `root` whose label passes `matches`.
    @MainActor
    func accessibilityElement(in root: Any, where matches: (String) -> Bool) -> NSObject? {
        guard let object = root as? NSObject else { return nil }
        if let label = askAccessibility(object, "accessibilityLabel") as? String, matches(label) { return object }
        for child in askAccessibility(object, "accessibilityChildren") as? [Any] ?? [] {
            if let found = accessibilityElement(in: child, where: matches) { return found }
        }
        return nil
    }

    /// Presses `element` as VoiceOver does.
    @MainActor
    func pressAccessibilityElement(
        _ element: NSObject?, sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let element = try #require(element, sourceLocation: sourceLocation)
        _ = element.perform(NSSelectorFromString("accessibilityPerformPress"))
    }

    /// SwiftUI's elements answer the accessibility protocol only through the Objective-C runtime,
    /// so they are read by selector.
    @MainActor
    private func askAccessibility(_ object: NSObject, _ selector: String) -> Any? {
        let selector = NSSelectorFromString(selector)
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector)?.takeUnretainedValue()
    }
#endif
