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
            case tune, site, siteUnderKey, siteAndTune
        }

        /// Where a click goes. The last line is the lowest link.
        enum Spot {
            case detailsMiddle, justAboveLastLine, lastLine, justBelowLastLine, besideLastLine, glyph
        }

        @Test(arguments: [
            (Links.tune, Spot.detailsMiddle, Control.recording), (.tune, .justAboveLastLine, .tune),
            (.tune, .lastLine, .tune), (.tune, .justBelowLastLine, .tune), (.tune, .besideLastLine, .recording),
            (.tune, .glyph, .play),
            (.site, .detailsMiddle, .recording), (.site, .justAboveLastLine, .site), (.site, .lastLine, .site),
            (.site, .justBelowLastLine, .site),
            // The key and tunings keep their clicks from the site line under them.
            (.siteUnderKey, .justAboveLastLine, .recording), (.siteUnderKey, .justBelowLastLine, .site),
            // Neither of two links takes the other's clicks.
            (.siteAndTune, .justAboveLastLine, .site), (.siteAndTune, .lastLine, .tune),
        ])
        func aClickReachesTheControlUnderIt(links: Links, spot: Spot, reached: Control) async throws {
            var taken: [Control] = []
            let site = MediaRow.SourceLine(
                title: "Slippery-Hill", url: try #require(URL(string: "https://www.slippery-hill.com")))
            let inset = RecordingRows.macRowInset
            let row = MediaRow(
                glyph: .play, title: "Jam", secondLine: .text("0:42"),
                keyTunings: links == .siteUnderKey
                    ? MediaKeyTunings(key: "D", mode: "major", tunings: [:], instruments: []) : nil,
                actionLabel: "Play", action: { taken.append(.play) }, open: { taken.append(.recording) },
                sourceLine: links == .tune ? nil : site,
                tuneLine: links == .tune || links == .siteAndTune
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
            let gap = Spacing(.large).rowLineGap
            let height =
                switch spot {
                case .detailsMiddle: inset + line + gap + line / 2
                case .justAboveLastLine: inset + line + gap + 2
                case .lastLine, .besideLastLine: inset + line / 2
                case .justBelowLastLine: inset - 2
                case .glyph: size.height / 2
                }
            let x: CGFloat =
                switch spot {
                case .glyph: size.width - 10
                case .besideLastLine: size.width / 2
                default: 10
                }
            // The view takes no clicks until its first update has run.
            try await eventually {
                try click(CGPoint(x: x, y: height), in: window)
                return taken.isEmpty == false
            }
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
