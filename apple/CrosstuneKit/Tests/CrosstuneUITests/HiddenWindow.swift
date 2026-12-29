#if os(macOS)
    import AppKit

    /// A see-through window below every other app's windows, so a test run never covers the
    /// developer's screen. An offscreen origin does not hold: AppKit moves a titled window, and a
    /// window presenting a sheet, back onto a screen. A sheet takes its parent's level.
    /// `reportsKey` makes the window claim key, so SwiftUI gives focus inside it while the
    /// developer's app keeps the real key window.
    @MainActor
    func hiddenWindow(
        size: CGSize, styleMask: NSWindow.StyleMask, appearance: NSAppearance.Name, reportsKey: Bool = false
    ) -> NSWindow {
        // A focused field makes AppKit's password AutoFill open a remote view, whose reply can run
        // the input method's one-time setup off the main thread, which aborts the test process.
        UserDefaults.standard.register(defaults: ["NSAutoFillHeuristicsEnabled": false])
        let rect = CGRect(origin: .zero, size: size)
        let window =
            reportsKey
            ? KeyReportingWindow(contentRect: rect, styleMask: styleMask, backing: .buffered, defer: false)
            : HiddenWindow(contentRect: rect, styleMask: styleMask, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        return window
    }

    private class HiddenWindow: NSWindow {
        private var ownFieldEditor: NSTextView?

        /// SwiftUI's text fields share one field editor in the whole process, so a field that gets
        /// focus in one window ends the typing in every other. An app has one key window, but suites
        /// that run at the same time each have their own. This window gives its fields an editor of
        /// the same class that no other window uses.
        override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
            guard let field = object as? NSTextField, let shared = field.cell?.fieldEditor(for: field) else {
                return super.fieldEditor(createFlag, for: object)
            }
            if ownFieldEditor == nil, createFlag { ownFieldEditor = type(of: shared).fieldEditor() }
            return ownFieldEditor
        }
    }

    private final class KeyReportingWindow: HiddenWindow {
        override var canBecomeKey: Bool { true }
        override var isKeyWindow: Bool { true }
    }
#endif
