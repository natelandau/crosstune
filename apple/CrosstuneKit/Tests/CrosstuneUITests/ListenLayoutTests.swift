import CrosstuneAudio
import CrosstuneDesign
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import SwiftUI
import Testing

@testable import CrosstuneUI

private func listenRecording(_ id: String = "r1") -> Recording {
    Recording(
        id: id, tuneID: nil, source: "microphone", addedAt: noon, label: "Jam", state: "ready",
        sourceDurationMs: 60_000, trimStartMs: 0, speedPercent: 100, pitchCents: 0)
}

private let noLoopWrites = LoopWriter(
    add: { _, _ in throw CancellationError() }, update: { _, _, _ in }, remove: { _ in })

/// The recording page's Listen player: what it opens on, what it leaves out, and how its tool
/// panels and scrubber behave.
@MainActor
@Suite struct ListenLayoutTests {
    private let audio = FakeAudio()
    private let player: PlayerModel

    init() {
        player = PlayerModel(audio: audio)
        audio.duration = 60
        player.audioSource = { id in
            RecordingAudioFile(
                url: URL(filePath: "/tmp/\(id).m4a"), file: RecordingFile(id: id, localState: .downloaded))
        }
    }

    private func practice() -> PracticeModel {
        PracticeModel(player: player, recording: listenRecording(), file: nil, writer: noLoopWrites, announce: { _ in })
    }

    /// Every page opens on Listen, with no tool open, whatever the last page was left on.
    @Test func pageOpensOnListen() {
        let first = practice()
        first.showPanel()
        first.isEditingLoops = true
        first.openTool = .speed
        first.leave()

        let next = practice()
        #expect(next.isEditingLoops == false)
        #expect(next.openTool == nil)
        #expect(
            RecordingPageArrangement.layout(
                width: 390, allowsWide: false, tab: RecordingPageTab.opening, recordingPlays: true, alwaysWide: false)
                == .listen)
    }

    /// Listen is the simple player: no mode picker, no zoom, no large clock, no loop switcher.
    @Test func listenHasNoModePickerZoomOrClock() throws {
        let text = SourceScan.withoutComments(
            try SourceScan.text(at: SourceScan.url(of: "RecordingScreen/ListenView.swift")))
        for banned in ["ZoomControl(", "PaneTabs(", "LoopSwitcher("] {
            #expect(text.contains(banned) == false, "ListenView draws \(banned)")
        }
    }

    /// A panel open as the window crosses the wide threshold keeps its tool and value, so it
    /// shows again in the new form.
    @Test func toolPanelSurvivesSizeClassChange() {
        let model = practice()
        model.showPanel()
        model.openTool = .speed
        model.setSpeed(75)
        #expect(ToolPanels.form(compactWidth: true, compactHeight: false) == .sheet)

        // Crossing the threshold folds the page, which takes the player away and shows it again.
        model.leave()
        model.showPanel()

        #expect(ToolPanels.form(compactWidth: false, compactHeight: false) == .popover)
        #expect(model.openTool == .speed)
        #expect(model.speedPercent == 75)
    }

    /// Only the current form shows the open tool, so the panel moves to the other form as the
    /// window changes size.
    @Test(
        arguments: [
            (ToolPanelForm.sheet, ToolPanelForm.sheet, PracticeTool?.some(.speed)),
            (.popover, .sheet, nil),
            (.popover, .popover, .speed),
            (.sheet, .popover, nil),
        ] as [(ToolPanelForm, ToolPanelForm, PracticeTool?)])
    func onlyTheCurrentFormShowsTheOpenTool(here: ToolPanelForm, current: ToolPanelForm, expected: PracticeTool?) {
        #expect(ToolPanels.shown(.speed, in: here, current: current) == expected)
    }

    /// Closing a panel in the current form closes its tool. A panel that goes because its form
    /// is no longer current, as the window crosses the width threshold, leaves the tool open to
    /// show again in the new form, and a stale close for another tool changes nothing.
    @Test(
        arguments: [
            (
                PracticeTool?.some(.speed), PracticeTool.speed, ToolPanelForm.popover, ToolPanelForm.popover,
                PracticeTool?.none
            ),
            (.speed, .speed, .sheet, .sheet, nil),
            (.speed, .speed, .popover, .sheet, .speed),
            (.speed, .speed, .sheet, .popover, .speed),
            (.pitch, .speed, .popover, .popover, .pitch),
        ] as [(PracticeTool?, PracticeTool, ToolPanelForm, ToolPanelForm, PracticeTool?)])
    func onlyACloseInTheCurrentFormClosesTheTool(
        open: PracticeTool?, dismissed: PracticeTool, here: ToolPanelForm, current: ToolPanelForm,
        expected: PracticeTool?
    ) {
        #expect(ToolPanels.openAfterDismissal(open, dismissed: dismissed, from: here, current: current) == expected)
    }

    /// A phone pins the tool row above the tab bar, except held sideways with a page too tall to
    /// fit, where the row scrolls with the page so the transport stays in reach.
    @Test(arguments: [
        (compactWidth: true, compactHeight: false, freeHeight: -200.0, pins: true),
        (compactWidth: true, compactHeight: true, freeHeight: 0.0, pins: true),
        (compactWidth: true, compactHeight: true, freeHeight: -40.0, pins: false),
        (compactWidth: false, compactHeight: false, freeHeight: 0.0, pins: false),
    ])
    func toolRowPinsUnlessASidewaysPageScrolls(
        _ row: (compactWidth: Bool, compactHeight: Bool, freeHeight: Double, pins: Bool)
    ) {
        let pins = PlayerLayout<EmptyView, EmptyView, EmptyView, EmptyView, EmptyView>.pinsTools(
            compactWidth: row.compactWidth, compactHeight: row.compactHeight,
            freeHeight: CGFloat(row.freeHeight))
        #expect(pins == row.pins)
    }

    /// On iPhone and iPad, loop mode keeps the transport and the tool row where Listen has them:
    /// its page ends where Listen's does and leaves the same free height, whether its own controls
    /// are taller or shorter than Listen's, and with the page fitting or scrolling.
    @Test(arguments: [
        // A phone held upright, with room to spare and with none.
        (viewport: 600.0, listen: 300.0, loopMode: 310.0, compactHeight: false),
        (viewport: 600.0, listen: 300.0, loopMode: 280.0, compactHeight: false),
        (viewport: 450.0, listen: 300.0, loopMode: 305.0, compactHeight: false),
        (viewport: 400.0, listen: 300.0, loopMode: 290.0, compactHeight: false),
        // A phone on its side.
        (viewport: 300.0, listen: 220.0, loopMode: 230.0, compactHeight: true),
        // An iPad at regular width, its controls in one row.
        (viewport: 1000.0, listen: 360.0, loopMode: 340.0, compactHeight: false),
        (viewport: 1000.0, listen: 360.0, loopMode: 375.0, compactHeight: false),
        (viewport: 700.0, listen: 420.0, loopMode: 435.0, compactHeight: false),
    ])
    func loopModeKeepsTheToolRowWhereListenHasIt(
        _ size: (viewport: Double, listen: Double, loopMode: Double, compactHeight: Bool)
    ) {
        let listen = PracticeLayout.stageFit(
            viewportHeight: size.viewport, otherHeight: size.listen, mainOtherHeight: nil,
            isCompactHeight: size.compactHeight)
        let loopMode = PracticeLayout.stageFit(
            viewportHeight: size.viewport, otherHeight: size.loopMode, mainOtherHeight: size.listen,
            isCompactHeight: size.compactHeight)
        #expect(
            size.listen + listen.waveformHeight + listen.gapHeight
                == size.loopMode + loopMode.waveformHeight + loopMode.gapHeight)
        #expect(listen.freeHeight == loopMode.freeHeight)
    }

    /// Loop mode holds the transport to Listen's last page height only in the layout Listen was
    /// measured in. After a rotation or a resize, that height would put the transport and the
    /// waveform in the wrong place, so loop mode takes its own fit.
    @Test(arguments: [
        (width: 390.0, compactHeight: false, pinsTools: true, holds: true),
        // An iPad window resized.
        (width: 600.0, compactHeight: false, pinsTools: true, holds: false),
        // Only the height class changes.
        (width: 390.0, compactHeight: true, pinsTools: true, holds: false),
        // Only the tool row's place changes.
        (width: 390.0, compactHeight: false, pinsTools: false, holds: false),
        // A phone turned on its side.
        (width: 844.0, compactHeight: true, pinsTools: true, holds: false),
        (width: 844.0, compactHeight: true, pinsTools: false, holds: false),
    ])
    func loopModeDropsListensHeightFromAnotherLayout(
        _ now: (width: Double, compactHeight: Bool, pinsTools: Bool, holds: Bool)
    ) {
        let listen = PracticeLayout.MainStageMeasurement(
            otherHeight: 300,
            layout: PracticeLayout.PlayerWindowLayout(width: 390, isCompactHeight: false, pinsTools: true))
        let layoutNow = PracticeLayout.PlayerWindowLayout(
            width: now.width, isCompactHeight: now.compactHeight, pinsTools: now.pinsTools)
        let fit = PracticeLayout.stageFit(
            viewportHeight: 600, otherHeight: 310, mainStage: listen, isCompactHeight: now.compactHeight
        ) { _ in layoutNow }
        let expected = PracticeLayout.stageFit(
            viewportHeight: 600, otherHeight: 310, mainOtherHeight: now.holds ? 300 : nil,
            isCompactHeight: now.compactHeight)
        #expect(fit == expected)
    }

    /// A drag on the scrubber seeks to its share of the recording.
    @Test func aDragOnTheScrubberSeeks() throws {
        let model = practice()
        model.overviewSeek(toFraction: try #require(ScrubDrag.fraction(atX: 150, width: 300)))
        #expect(model.positionMs == 30_000)
    }

    /// Twelve one-second loops spread over three minutes on a phone-wide scrubber: no two marks
    /// overlap, no two targets overlap, and a tap anywhere in a target lands on the nearest mark.
    @Test func twelveShortLoopsKeepSeparateTargets() {
        let loops = (0..<12).map { index in
            LoopMarksView.Loop(
                id: "l\(index)", startMs: index * 15_000, endMs: index * 15_000 + 1000, color: index % 6,
                name: "Loop \(index)")
        }
        let marks = LoopMarksView.marks(for: loops, lengthMs: 180_000, width: 358)
        #expect(marks.map(\.id) == loops.map(\.id))
        for (earlier, later) in zip(marks, marks.dropFirst()) {
            #expect(earlier.markLeft + earlier.markWidth <= later.markLeft, "\(earlier.id) overlaps \(later.id)")
            #expect(
                earlier.targetLeft + earlier.targetWidth <= later.targetLeft,
                "\(earlier.id)'s target overlaps \(later.id)'s")
        }
        for mark in marks {
            #expect(mark.targetLeft <= mark.markLeft)
            #expect(mark.targetLeft + mark.targetWidth >= mark.markLeft + mark.markWidth)
        }
        // Every point of every target is nearer its own mark than any other.
        for mark in marks {
            for x in stride(from: mark.targetLeft, to: mark.targetLeft + mark.targetWidth, by: 0.5) {
                for other in marks where other.id != mark.id {
                    #expect(
                        distance(x, to: mark) <= distance(x, to: other),
                        "a tap at \(x) lands on \(mark.id), nearer \(other.id)")
                }
            }
        }
    }

    private func distance(_ x: Double, to mark: LoopMarks.Mark) -> Double {
        if x < mark.markLeft { return mark.markLeft - x }
        return max(0, x - (mark.markLeft + mark.markWidth))
    }
}
