import CrosstuneDesign
import CrosstuneStore
import Foundation

/// What loop editing's main button shows, read once for each of its redraws.
struct MainButtonState: Equatable {
    let deletes: Bool
    let reason: String?
    let canPress: Bool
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

    /// The loop the Repeating line names, or nil to leave its space empty: none repeats, or a
    /// list plays this recording and leads its playback.
    var repeatingLineLoop: RecordingLoop? {
        guard isRepeating, !(isCurrent && player.queue != nil) else { return nil }
        return selected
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

    /// Makes a loop around the playhead and selects it, or says why it cannot, which the N key
    /// needs since no reason shows on screen. With no audio to play, the player's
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

    /// The loop switcher's middle: the selected loop's name, or No loop with none; nil with no
    /// loops at all, when the switcher is gone.
    var switcherLabel: String? {
        if let selected { return name(selected) }
        return placedLoops.isEmpty ? nil : PracticeText.noLoop
    }

    /// Whether Previous and Next have loops to step through now.
    var canStepLoops: Bool {
        isLoaded && !placedLoops.isEmpty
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
    /// name field saves what it holds, and a menu's Rename still waiting is dropped.
    func leaveLoopEditing() {
        pendingMenuRename?.cancel()
        pendingMenuRename = nil
        saveOpenRename()
        isEditingLoops = false
    }

    /// The player has become unavailable, as when the recording can no longer be used while the
    /// page is open: the open tool's panel closes and loop editing goes back to Listen, rather
    /// than leaving a panel or loop editing that can do nothing.
    func becameUnavailable() {
        openTool = nil
        if isEditingLoops { leaveLoopEditing() }
    }

    /// The loop the playhead is in, if any.
    private var loopAtPlayhead: PlacedLoop? {
        LoopModel.loop(at: playheadMs, in: placedLoops)
    }

    /// What loop editing's main button shows at the playhead now: Delete Loop while the playhead
    /// is inside the selected loop, otherwise New Loop; why it can do nothing here, read as its
    /// hint, nil when it can act; and whether it can act, which takes audio to play. Inside a
    /// loop it always can, since it selects or deletes that loop.
    var mainButton: MainButtonState {
        let inside = loopAtPlayhead
        let reason = inside == nil ? newLoopReason : nil
        return MainButtonState(
            deletes: selectedID != nil && inside?.id == selectedID, reason: reason,
            canPress: isLoaded && reason == nil)
    }

    /// The main button, at the playhead it settles at: deletes the selected loop the playhead is
    /// in, selects any other loop it is in, or makes a loop around it. True when it deleted, so
    /// focus can leave the button that changed under it.
    @discardableResult
    func pressMainButton() -> Bool {
        guard isLoaded else { return false }
        settleMomentumScroll()
        guard let inside = loopAtPlayhead else {
            newLoop()
            return false
        }
        if inside.id == selectedID { return deleteSelected() }
        selectAnnouncing(inside.id)
        return false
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
    /// while the playhead stays inside; nothing is written until ``commitHandles(_:)``.
    func moveHandles(to proposed: LoopSpan, byKeyStep: Bool = false) {
        guard let row = selected, let shown = shownSpan(row.id) else { return }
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
    /// one a pinch took over, or one back where it began, writes nothing.
    func commitHandles(_ proposed: LoopSpan) {
        guard let drag = handleDrag else { return }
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
