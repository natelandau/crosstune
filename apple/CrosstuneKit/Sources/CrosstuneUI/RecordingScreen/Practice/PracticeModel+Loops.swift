import CrosstuneDesign
import CrosstuneStore
import Foundation

/// What loop mode's New Loop button shows, read once for each of its redraws.
struct NewLoopButtonState: Equatable {
    let canPress: Bool
    /// Why it cannot act, given only as its VoiceOver hint and its Mac tooltip, so the page
    /// never changes height as the playhead moves; nil when it can, or when there is no audio,
    /// which the player's own status explains.
    let reason: String?

    /// What a pointer resting on the button shows: why it cannot act, or its name.
    var tooltip: String {
        reason ?? PracticeText.newLoop
    }
}

/// A loop's place on the trimmed timeline, as loop mode's times row shows it.
struct LoopTimes: Equatable {
    let startMs: Int64
    let lengthMs: Int64
    let endMs: Int64
}

/// Loop editing's commands, the keys that edit the selected loop, and its handles.
extension PracticeModel {
    /// Half of the 44 points a handle's target spans around a loop's edge.
    static let handleReach: Double = 22
    /// How near either end of the waveform a handle's drag starts scrolling it.
    static let autoPanZone: Double = 24
    /// How far the waveform scrolls each step with the pointer at the very edge.
    static let autoPanMax: Double = 8

    /// How far a held handle scrolls the waveform each step at `depth` from -1 to 1 into a
    /// side's zone.
    static func autoPanMs(depth: Double, pointsPerSecond: Double) -> Int64 {
        Int64((depth * autoPanMax * 1000 / pointsPerSecond).rounded())
    }

    /// How far from the center, in ms, a time stays in view before a reveal moves to it.
    static func revealReachMs(width: Double, pointsPerSecond: Double) -> Double {
        max(0, width / 2 - autoPanZone) / pointsPerSecond * 1000
    }

    /// Every loop as shown, drafts included, by start. Kept until the loops, the selection, or
    /// the drafts change, since a playback frame reads it several times.
    var placedLoops: [PlacedLoop] {
        let key = PlacedLoopsKey(loops: loops, selected: selected, drafts: drafts, activeKey: activeKey)
        if let cached = placedLoopsCache, cached.key == key { return cached.loops }
        var rows = key.loops
        if let selected, !rows.contains(where: { $0.id == selected.id }) { rows.append(selected) }
        let placed = rows.map { PlacedLoop(id: $0.id, span: shownSpan(of: $0), color: $0.color) }
            .sorted { $0.span.startMs < $1.span.startMs }
        placedLoopsCache = (key, placed)
        return placed
    }

    // MARK: Loop marks and the Repeating line

    /// Every loop as Listen marks it under the scrubber, on the trimmed timeline, by start.
    var markedLoops: [LoopMarksView.Loop] {
        let rows = rowsByID
        return placedLoops.compactMap { placed in
            guard let row = rows[placed.id] else { return nil }
            let start = min(max(placed.span.startMs - trimStartMs, 0), lengthMs)
            let end = min(max(placed.span.endMs - trimStartMs, start), lengthMs)
            return LoopMarksView.Loop(
                id: placed.id, startMs: Int(start), endMs: Int(end), color: placed.color, name: name(row))
        }
    }

    /// A tap on loop `id`'s mark: repeats it, or stops it when it is the loop repeating.
    func toggleRepeat(loopID id: String) {
        guard !(id == selectedID && isRepeating) else {
            stopRepeating()
            return
        }
        selectAnnouncing(id)
    }

    /// Stops the repeating loop, so the whole recording plays on from where it is. VoiceOver
    /// hears which loop stopped, since the Repeating line it read goes away.
    func stopRepeating() {
        guard !isCurrent else {
            insertedID = nil
            player.loops.stopRepeating(announce: announce)
            return
        }
        LoopPlayback.stopRepeating(isRepeating ? selected.map(name) : nil, clear: { select(nil) }, announce: announce)
    }

    /// The loop the Repeating line names, or nil to leave its space empty while none repeats or
    /// while a list plays this recording, which the list leads.
    var repeatingLineLoop: RecordingLoop? {
        isRepeating && !listPlaysRecording ? selected : nil
    }

    // MARK: New, delete, previous, next

    /// Where New loop would go now, or why it cannot.
    var newLoopState: LoopModel.NewLoop {
        LoopModel.newLoop(at: playheadMs, in: placedLoops, bounds: bounds)
    }

    /// Why New loop is off, read as its hint and announced when N is refused; nil when it would
    /// make a loop.
    var newLoopReason: String? {
        switch newLoopState {
        case .span: nil
        case .inside(let id): PracticeText.insideLoop(row(id).map(name) ?? "")
        case .noRoom: PracticeText.noRoom
        case .atCap: PracticeText.loopLimit
        }
    }

    /// New Loop's press. Inside a loop that is not selected it selects that loop, the quickest
    /// way to pick the loop the playhead is in; elsewhere it makes a loop as ``newLoop()`` does.
    func pressNewLoop() {
        guard isLoaded else { return }
        settleMomentumScroll()
        if let inside = LoopModel.loop(at: playheadMs, in: placedLoops), inside.id != selectedID {
            selectAnnouncing(inside.id)
            return
        }
        newLoop()
    }

    /// Makes a loop around the playhead and selects it, or says why it cannot, so a press of the
    /// N key gets the reason without a look at the button. With no audio to play, the player's
    /// own status says why, and nothing is made.
    func newLoop() {
        guard isLoaded else { return }
        settleMomentumScroll()
        guard case .span(let span) = newLoopState else {
            if let newLoopReason { announce(newLoopReason) }
            return
        }
        let recordingID = recording.id
        run { [self] in
            do {
                let row = try await writer.add(recordingID, span)
                insertedID = row.id
                select(row)
                announce(PracticeText.loopCreated)
            } catch {
                report(error)
            }
        }
    }

    /// Delete: removes the selected loop at once, which plays on straight through; false with
    /// none selected.
    @discardableResult
    func deleteSelected() -> Bool {
        guard isLoaded, let id = selectedID else { return false }
        deleteLoop(id)
        return true
    }

    /// Removes loop `id` at once, as its menu's Delete Loop does. Deleting the selected loop
    /// plays on straight through; deleting another leaves the selection as it is.
    func deleteLoop(_ id: String) {
        guard isLoaded else { return }
        if renaming == id { cancelRename() }
        if id == selectedID { select(nil) }
        run { [self] in
            do { try await writer.remove(id) } catch { report(error) }
        }
    }

    /// Whether the recording has a loop, stored or selected. It reads only the stored rows, never
    /// a handle's move, so a drag never redraws what follows it.
    var hasLoops: Bool {
        !loops.isEmpty || selected != nil
    }

    /// The loop switcher's middle: the selected loop's name, No loop with none selected, or No
    /// loops yet while the recording has none.
    var switcherLabel: String {
        if let selected { return name(selected) }
        return hasLoops ? PracticeText.noLoop : PracticeText.noLoopsYet
    }

    /// The selected loop's start, length, and end on the trimmed timeline, a handle's move
    /// included, for the times row; nil with none selected.
    var selectedLoopTimes: LoopTimes? {
        guard let id = selectedID, let span = shownSpan(id) else { return nil }
        return LoopTimes(
            startMs: span.startMs - trimStartMs, lengthMs: span.endMs - span.startMs, endMs: span.endMs - trimStartMs)
    }

    /// Whether Previous and Next have loops to step through now.
    var canStepLoops: Bool {
        isLoaded && hasLoops
    }

    /// Previous or Next: selects the loop that way, bringing its start under the playhead, or No
    /// loop between the last loop and the first, which plays the whole recording on.
    func step(_ direction: LoopModel.Direction) {
        guard isLoaded else { return }
        settleMomentumScroll()
        let placed = placedLoops
        let id = LoopModel.steppedLoop(direction, in: placed, selectedID: selectedID)
        guard let target = placed.first(where: { $0.id == id }) else {
            select(nil)
            announce(PracticeText.noLoop)
            return
        }
        selectAnnouncing(target.id)
        seek(toMs: target.span.startMs - trimStartMs)
    }

    /// Selects loop `id` and tells VoiceOver its name, for a selection the person made by a tap,
    /// a key, or Previous and Next.
    func selectAnnouncing(_ id: String) {
        select(id)
        if let row = row(id) { announce(PracticeText.loopSelected(name(row))) }
    }

    // MARK: Loop editing

    /// The Loops tool: opens loop editing, or on a second press goes back to Listen.
    func toggleLoopEditing() {
        if isEditingLoops {
            leaveLoopEditing()
        } else {
            isEditingLoops = true
        }
    }

    /// Done: goes back to Listen. The selection stays, so a selected loop repeats on; an open
    /// name field saves what it holds, and a menu's Rename still waiting is dropped. The handles
    /// leave the screen, so a drag of them goes back unwritten, and arrow-key steps are written
    /// where they left the loop.
    func leaveLoopEditing() {
        pendingMenuRename?.cancel()
        pendingMenuRename = nil
        saveOpenRename()
        commitHandleKeySteps()
        cancelHandleDrag()
        handleDrag = nil
        isEditingLoops = false
    }

    /// The player has become unavailable, as when the recording can no longer be used while the
    /// page is open: the open tool's panel closes and loop editing goes back to Listen, rather
    /// than leaving a panel or loop editing that can do nothing.
    func becameUnavailable() {
        openTool = nil
        if isEditingLoops { leaveLoopEditing() }
    }

    /// New Loop at the playhead now. Inside a loop that is not selected it selects that loop;
    /// it is off inside the selected loop, where no loop fits, and with no audio.
    var newLoopButton: NewLoopButtonState {
        guard isLoaded else { return NewLoopButtonState(canPress: false, reason: nil) }
        if let inside = LoopModel.loop(at: playheadMs, in: placedLoops), inside.id != selectedID {
            return NewLoopButtonState(canPress: true, reason: nil)
        }
        let reason = newLoopReason
        return NewLoopButtonState(canPress: reason == nil, reason: reason)
    }

    /// How long a loop menu's Rename waits before its field opens: longer than the system
    /// menu's dismissal animation, which takes the keyboard back from a field opened sooner.
    static let menuDismissDelay: Duration = .milliseconds(500)

    /// A loop menu's Rename: saves a field open on another loop now, then opens loop `id`'s
    /// field after ``menuDismissDelay``. Leaving loop editing or opening another name field
    /// first drops it.
    func renameFromMenu(_ id: String) {
        saveOpenRename()
        pendingMenuRename?.cancel()
        let sleep = sleep
        pendingMenuRename = Task { [weak self] in
            do {
                try await sleep(Self.menuDismissDelay)
            } catch is CancellationError {
                return
            } catch {
                self?.report(error)
                return
            }
            guard !Task.isCancelled, let self else { return }
            pendingMenuRename = nil
            beginRename(id)
        }
    }

    /// Whether loop `id` fades, as every loop but the selected one does while one is selected.
    /// A loop whose name field is open never fades, so the field reads in full.
    func fades(_ id: String) -> Bool {
        selectedID != nil && id != selectedID && renaming != id
    }

    // MARK: Keys

    /// A key that edits loops or the zoom, which Listen answers by opening loop editing first.
    enum LoopShortcut: CaseIterable {
        case newLoop, setStart, setEnd, delete, rename, zoomIn, zoomOut, fit
    }

    /// Runs `shortcut`, opening loop editing first when Listen is showing. False, with Listen left
    /// as it is, when there is nothing for the key to act on: no audio yet, or no selected loop
    /// for an edge, Delete, or Rename.
    @discardableResult
    func perform(_ shortcut: LoopShortcut) -> Bool {
        switch shortcut {
        case .newLoop, .zoomIn, .zoomOut, .fit: guard isLoaded else { return false }
        case .setStart, .setEnd, .delete: guard isLoaded, selectedID != nil else { return false }
        case .rename: guard selectedID != nil, renaming == nil else { return false }
        }
        isEditingLoops = true
        var acted = true
        switch shortcut {
        case .newLoop: newLoop()
        case .setStart: setEdge(.start)
        case .setEnd: setEdge(.end)
        case .delete: acted = deleteSelected()
        case .rename: _ = renameSelected()
        case .zoomIn: zoom(by: WaveformSteps.zoomStep)
        case .zoomOut: zoom(by: 1 / WaveformSteps.zoomStep)
        case .fit: fit()
        }
        return acted
    }

    /// `[` or `]`: the selected loop's `edge` to the playhead, held to the room around it.
    func setEdge(_ edge: LoopModel.Edge) {
        guard isLoaded, let row = selected else { return }
        settleMomentumScroll()
        let span = Self.span(row)
        let next = LoopModel.resize(span, edge: edge, to: playheadMs, bounds: room(around: span, of: row.id))
        if next != span { write(row.id, next) }
    }

    /// What VoiceOver reads for a handle: "B part start, 0:58.3".
    func handleValue(_ edge: LoopModel.Edge) -> String {
        guard let row = selected, let span = shownSpan(row.id) else { return "" }
        return Self.handleValue(
            edge, of: name(row), atMs: edge == .start ? span.startMs : span.endMs, from: trimStartMs)
    }

    /// The value of loop `name`'s `edge` at `ms` in the source, timed from `trimStartMs`.
    static func handleValue(_ edge: LoopModel.Edge, of name: String, atMs ms: Int64, from trimStartMs: Int64) -> String
    {
        PracticeText.handle(
            name, edge: edge == .start ? "start" : "end",
            time: RecordingScreenText.preciseTime(milliseconds: ms - trimStartMs))
    }

    /// The free span around loop `id` at `span`, up to its neighbors or the trim.
    private func room(around span: LoopSpan, of id: String) -> LoopSpan {
        LoopModel.room(around: span, in: placedLoops.filter { $0.id != id }, bounds: bounds)
    }

    // MARK: Handles

    /// `sourceMs` as the handles place it: seconds on the trimmed timeline.
    func handleSeconds(_ sourceMs: Int64) -> Double {
        HandleTime.seconds(sourceMs, from: trimStartMs)
    }

    /// A handle's place, in seconds on the trimmed timeline, as a time in the source.
    func sourceMs(handleSeconds seconds: Double) -> Int64 {
        HandleTime.sourceMs(seconds, from: trimStartMs)
    }

    /// Where the selected loop's handles snap besides the playhead: the ends of the room around
    /// it, its neighbors or the trim.
    var handleSnapPointsMs: [Int64] {
        guard let row = selected, let span = shownSpan(row.id) else { return [] }
        let room = room(around: span, of: row.id)
        return [room.startMs, room.endMs]
    }

    /// The handles have the selected loop at `proposed`, one edge moved by a drag or, with
    /// `byKeyStep`, by an arrow-key step. Shown as a draft held to the room around it, and played
    /// while the playhead stays inside; nothing is written until ``commitHandles(_:)``. Outside
    /// loop mode it does nothing, so a gesture still running as loop mode closes moves nothing.
    func moveHandles(to proposed: LoopSpan, byKeyStep: Bool = false) {
        guard isEditingLoops, let row = selected, let shown = shownSpan(row.id) else { return }
        if handleDrag == nil {
            guard let part = HandleDrag.Part(from: shown, to: proposed) else { return }
            saveOpenRename()
            handleDrag = HandleDrag(
                id: row.id, part: part, isKeySteps: byKeyStep, origin: shown, room: room(around: shown, of: row.id))
        }
        guard let drag = handleDrag, drag.id == row.id, !drag.isCancelled else { return }
        let span = drag.placed(proposed)
        activeKey = drag.id
        putDraft(drag.id, span)
        // A loop dragged off the playhead takes it along on release instead.
        if playheadMs >= span.startMs, playheadMs < span.endMs {
            hold(drag.id, span)
        }
    }

    /// The handles let go with the loop at `proposed`: a move that changed it writes it once;
    /// one a pinch took over, or one back where it began, writes nothing. Outside loop mode it
    /// writes nothing either.
    func commitHandles(_ proposed: LoopSpan) {
        guard isEditingLoops, let drag = handleDrag else { return }
        handleDrag = nil
        activeKey = nil
        guard !drag.isCancelled else { return }
        let span = drag.placed(proposed)
        guard let row = row(drag.id), Self.span(row) != span else {
            letGo(drag.id)
            return
        }
        write(drag.id, span)
    }

    /// Writes a run of arrow-key steps where it has left the loop, as if the key were let go.
    /// A drag is left alone.
    func commitHandleKeySteps() {
        guard let drag = handleDrag, drag.isKeySteps, !drag.isCancelled, let shown = shownSpan(drag.id) else {
            return
        }
        commitHandles(shown)
    }

    /// A pinch took over the handles' move: the loop goes back unwritten, and the move takes no
    /// more steps until the handles let go.
    func cancelHandleDrag() {
        guard let drag = handleDrag, !drag.isCancelled else { return }
        handleDrag?.isCancelled = true
        activeKey = nil
        letGo(drag.id)
    }

    /// Scrolls the waveform under a held handle, `depth` from -1 to 1 into a side's zone, faster
    /// deeper in.
    func scrollUnderHandle(depth: Double) {
        guard let scale else { return }
        seek(byMs: Self.autoPanMs(depth: depth, pointsPerSecond: scale))
    }

    private func letGo(_ id: String) {
        dropDraft(id)
        if id == selectedID { hold(id, nil) }
    }
}
