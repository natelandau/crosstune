#if os(macOS)
    import AppKit
    import CrosstuneDesign
    import CrosstuneTestSupport
    import SwiftUI
    import Testing

    @testable import CrosstuneUI

    /// Which control of a recording's row takes a click, by sending a hidden window its events.
    @MainActor
    @Suite(.serialized) struct MediaRowTapTests {
        enum Control {
            case recording, site, tune, play
        }

        /// The lines under the row's details, each one a control.
        enum Links {
            case tune, site, siteAndTune
        }

        /// Where a click goes. The last line is the lowest link.
        enum Spot {
            case lastLine, besideLastLine, glyph
        }

        @Test(arguments: [
            (Links.tune, Spot.lastLine, Control.tune), (.tune, .besideLastLine, .recording), (.tune, .glyph, .play),
            (.site, .lastLine, .site), (.siteAndTune, .lastLine, .tune),
        ])
        func aClickReachesTheControlUnderIt(links: Links, spot: Spot, reached: Control) async throws {
            var taken: [Control] = []
            let site = MediaRow.SourceLine(
                title: "Slippery-Hill", url: try #require(URL(string: "https://www.slippery-hill.com")))
            let inset = RecordingRows.macRowInset
            let row = MediaRow(
                glyph: .play, title: "Jam", secondLine: .text("0:42"),
                actionLabel: "Play", action: { taken.append(.play) }, open: { taken.append(.recording) },
                sourceLine: links == .tune ? nil : site,
                tuneLine: links != .site
                    ? MediaRow.TuneLine(title: "Soldier's Joy") { taken.append(.tune) } : nil
            )
            .padding(.vertical, inset)
            .environment(
                \.openURL,
                OpenURLAction { _ in
                    taken.append(.site)
                    return .handled
                })
            let size = CGSize(width: 300, height: hostedSize(row, width: 300).height)
            let window = hiddenWindow(size: size, styleMask: [.borderless], appearance: .aqua)
            defer { window.close() }
            window.contentView = NSHostingView(rootView: row)
            window.orderBack(nil)

            let line = hostedSize(Text(verbatim: "Jam").font(.platform(.footnote))).height
            let lastLine = CGPoint(x: 10, y: inset + line / 2)
            let point =
                switch spot {
                case .lastLine: lastLine
                case .besideLastLine: CGPoint(x: size.width / 2, y: lastLine.y)
                case .glyph: CGPoint(x: size.width - 10, y: size.height / 2)
                }
            // The row can take clicks before the links over it do, so wait for a link to take one.
            try await eventually {
                taken = []
                try click(lastLine, in: window)
                return taken == [.site] || taken == [.tune]
            }
            taken = []
            try click(point, in: window)
            #expect(taken == [reached])
        }

        private func click(_ point: CGPoint, in window: NSWindow) throws {
            func event(_ type: NSEvent.EventType) throws -> NSEvent {
                try #require(
                    NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            }
            // An AppKit button waits in its press for the release, so the release is queued first.
            NSApp.postEvent(try event(.leftMouseUp), atStart: true)
            window.sendEvent(try event(.leftMouseDown))
            // A SwiftUI button returns from its press at once, and leaves the release in the queue.
            if let release = NSApp.nextEvent(matching: .leftMouseUp, until: nil, inMode: .default, dequeue: true) {
                window.sendEvent(release)
            }
        }
    }
#endif
