#if os(macOS)
    import AppKit
    import Testing

    /// How many tests read accessibility elements now. The switch is the whole process's, and suites
    /// take turns on the main actor, so the first to finish must not turn it off for the rest.
    @MainActor private var accessibilityReaders = 0

    /// Has SwiftUI build every window's accessibility elements, which it does only while assistive
    /// technology asks. Call the returned closure once to stop.
    @MainActor
    func buildAccessibilityElements() -> () -> Void {
        accessibilityReaders += 1
        setEnhancedUserInterface(true)
        return {
            accessibilityReaders -= 1
            if accessibilityReaders == 0 { setEnhancedUserInterface(false) }
        }
    }

    @MainActor
    private func setEnhancedUserInterface(_ isOn: Bool) {
        // The setter is reached by selector, as AppKit offers no other way to set this.
        NSApplication.shared.perform(
            NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: isOn),
            with: "AXEnhancedUserInterface")
    }

    /// The first accessibility element under `root` whose label, or whose text when it has none,
    /// passes `matches`.
    @MainActor
    func accessibilityElement(in root: Any, where matches: (String) -> Bool) -> NSObject? {
        guard let object = root as? NSObject else { return nil }
        let spoken = askAccessibility(object, "accessibilityLabel") ?? askAccessibility(object, "accessibilityValue")
        if let spoken = spoken as? String, matches(spoken) { return object }
        for child in accessibilityChildren(of: object) {
            if let found = accessibilityElement(in: child, where: matches) { return found }
        }
        return nil
    }

    /// A table's children stand for its rows and do not lead to what the rows hold, so the views in
    /// its rows take their place.
    @MainActor
    private func accessibilityChildren(of object: NSObject) -> [Any] {
        guard let table = object as? NSTableView else {
            return askAccessibility(object, "accessibilityChildren") as? [Any] ?? []
        }
        return (0..<table.numberOfRows)
            .compactMap { table.rowView(atRow: $0, makeIfNecessary: false) }
            .flatMap(\.subviews)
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
