import CrosstuneCommands
import CrosstuneDesign
import CrosstuneRecording
import MapKit
import SwiftUI

/// The map of where recordings were made, with a pin for each place and one for places too near
/// each other to tap apart. A tap on a place opens it in the model, and a tap on a group zooms in
/// until the group splits. Set the model's `region` to move the map.
struct RecordingsMapView: View {
    let model: RecordingsMapModel
    /// How far content over the map, such as a player or the open place's panel, reaches in from
    /// each edge. The map keeps its places, the region the model holds, and Apple's legal link
    /// clear of it. A change leaves the ground where it is, unless it covers the open place's pin.
    /// Nothing on the map takes a tap past these edges, so the row of controls, which leaves most
    /// of the map's top in view, is not among them.
    let coveredEdges: EdgeInsets
    /// How far down from the map's top the controls over it reach, for the open place's pin to come
    /// into view clear of them.
    let controlReach: CGFloat
    /// Whether the map also answers taps past `coveredEdges`, for a map that shows between and
    /// beside what covers them.
    let takesTapsPastEdges: Bool
    /// A tap on the map away from every pin.
    let onEmptyTap: () -> Void

    @State private var position: MapCameraPosition
    @State private var motion = MapMotion()
    /// The `coveredEdges` the map has taken.
    @State private var clearedEdges: EdgeInsets
    /// Counts the changes of `clearedEdges`, each of which moves the map by about a pixel. MapKit
    /// takes new edges only when its view is laid out, and new edges alone do not lay it out.
    @State private var nudges = 0
    /// Nil until the map first comes to rest, so no pin is drawn at a wrong zoom.
    @State private var level: Double?
    @State private var pins: [MapPin] = []
    @AccessibilityFocusState private var focusedPin: MapPin.ID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locationAccess) private var access
    @Environment(\.mapIsOnShow) private var isOnShow
    @Environment(\.scenePhase) private var scenePhase

    init(
        model: RecordingsMapModel, coveredEdges: EdgeInsets = EdgeInsets(), controlReach: CGFloat = mapControlReach,
        takesTapsPastEdges: Bool = false, onEmptyTap: @escaping () -> Void = {}
    ) {
        self.model = model
        self.coveredEdges = coveredEdges
        self.controlReach = controlReach
        self.takesTapsPastEdges = takesTapsPastEdges
        self.onEmptyTap = onEmptyTap
        _clearedEdges = State(initialValue: coveredEdges)
        // Not a fit of the places: MapKit reports nothing when the first fit leaves the map where it is.
        _position = State(initialValue: .region(model.region ?? MapFraming.region(around: [])))
    }

    var body: some View {
        // Read here, since a change read only inside the map's content does not redraw a pin.
        let openPlace = model.openPlace
        let showsPosition = Self.drawsPosition(
            asked: model.showsPosition, access: access?.status, isOnShow: isOnShow, phase: scenePhase)
        // Turning or tilting the map would change the ground across its width, and so the groups.
        Map(position: $position, interactionModes: [.pan, .zoom]) {
            ForEach(pins) { pin in
                Annotation(coordinate: pin.coordinate, anchor: anchor(pin.offset)) {
                    MapPinView(pin: pin, isOpen: pin.holds(openPlace)) { select(pin) }
                        .accessibilityFocused($focusedPin, equals: pin.id)
                } label: {
                    Text(pin.title).contentMask()
                }
                // MapKit leaves out a name that has no room.
                .annotationTitles(pin.isGroup ? .hidden : .automatic)
            }
            if showsPosition { UserAnnotation() }
        }
        // The position's dot takes the map's tint. In the app's own it looks like the open pin.
        .tint(Palette.accent)
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls {}
        // A tap on a pin never reaches the map.
        .onTapGesture { location in
            // MapKit opens the legal link itself, and the tap also comes here, measured from the
            // corner of the clear part.
            if !MapFraming.legalLinkArea(in: motion.size, clearOf: clearedEdges).contains(location) { onEmptyTap() }
        }
        .onMapCameraChange(frequency: .continuous) { context in
            if motion.take(context.region, context.camera, byPerson: position.positionedByUser) {
                motion.isMoving = true
            }
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            motion.isMoving = false
            comeToRest(context.region, context.camera, byPerson: position.positionedByUser)
        }
        .safeAreaPadding(clearedEdges)
        // With the map's own drag, which also starts past the edges.
        .contentShape(.rect)
        .simultaneousGesture(
            SpatialTapGesture().onEnded { tapPastEdges(at: $0.location) }, isEnabled: takesTapsPastEdges
        )
        .offset(nudge)
        .contentMask()
        .onGeometryChange(for: CGSize.self) {
            $0.size
        } action: { size in
            motion.size = size
            // The map can come to rest while all of it is covered. Its zoom during a move is not the
            // one it ends at.
            if level == nil, !motion.isMoving { updateLevel() }
            takeCover()
        }
        .onChange(of: coveredEdges) { takeCover() }
        .onChange(of: model.openings) { takeCover() }
        .onChange(of: PinsInput(places: model.places, level: level), initial: true) { _, input in
            pins = input.level.map { MapPin.pins(input.places, level: $0) } ?? []
        }
        .onChange(of: openPlace) { former, now in
            guard let former, now == nil else { return }
            // A turn later, once what showed the place has gone.
            Task { focusedPin = pins.first { $0.holds(former) }?.id }
        }
        .onChange(of: model.positionToShow, initial: true) {
            guard let position = model.takePositionToShow() else { return }
            model.region = MapFraming.region(showing: position.clCoordinate, from: model.region, in: clearSize)
        }
        .onChange(of: model.zoomSteps) {
            model.takeZoom(from: motion.shown?.region, byPerson: position.positionedByUser)
        }
        .onChange(of: model.places, initial: true) {
            // The first fit waits for the map's size.
            if motion.size.width > 0 { model.fitPlacesIfNew() }
        }
        .onChange(of: model.region.map(MapArea.init), initial: true) { former, _ in
            guard let region = model.nextMove() else { return }
            motion.turn = nil
            // The first view has nothing to move from.
            let animation = former == nil ? nil : moveAnimation
            withAnimation(animation) { position = .region(region) }
        }
        // A later view of the map can have another size, which this one's last step does not know.
        .onDisappear { motion.settling?.cancel() }
    }

    /// Whether the map draws the dot at the musician's position. MapKit reads the position itself
    /// for as long as the map holds the dot, so a map no one can see must not.
    static func drawsPosition(
        asked: Bool, access: LocationAccess.Status?, isOnShow: Bool, phase: ScenePhase
    ) -> Bool {
        asked && access == .allowed && isOnShow && phase == .active
    }

    /// The size of the part of the map nothing covers. Worked out rather than measured, so it is
    /// never a turn behind the panel.
    private var clearSize: CGSize { MapFraming.clearSize(of: motion.size, edges: coveredEdges) }

    /// Fits the map to its size and to what covers it now. Call it as either changes. When a device
    /// turns they change in the same frame, where an `onChange` of the size can be left out or
    /// still hold the former one.
    private func takeCover() {
        let now = MapCover(size: motion.size, edges: coveredEdges, openings: model.openings)
        guard let former = motion.fit(now, orFrom: clearedEdges) else { return }
        let clear = MapFraming.clearSize(of: now.size, edges: now.edges)
        model.fitMargins = pinMargins(in: clear)
        if motion.shown != nil {
            model.regionSize = clear
        } else {
            // Another view of the map, at another size, set the model's region.
            let first = model.resizeRegion(to: clear)
            if let first { position = .region(first) }
            // Only `nextMove` starts this move. The model does not take a report of one it has not begun.
            model.fitPlacesIfNew()
            // MapKit reports no move to where the map is already. Any other move it reports.
            if let early = motion.early, first.map({ MapFraming.isAt($0, shown: early.region) }) ?? true {
                comeToRest(early.region, early.camera, byPerson: false)
            }
            motion.early = nil
        }
        if former.edges != now.edges || (former.size != now.size && former.size != .zero) {
            cover(now, insteadOf: former)
        } else if former.openings != now.openings {
            uncoverOpenPin(isOpening: true)
        }
    }

    /// Records where the map came to rest, unless its report is not true of the map as it is now.
    private func comeToRest(_ region: MKCoordinateRegion, _ camera: MapCamera, byPerson: Bool) {
        guard motion.take(region, camera, byPerson: byPerson) else { return }
        updateLevel()
        model.mapMoved(to: region, byPerson: byPerson)
    }

    /// Gives the map new edges or a new size at the same zoom, then lets a move under way go on to
    /// its end. New edges alone leave the ground where it is. A new size, as when the device turns,
    /// keeps the middle of the clear part. The open place's pin stays in view if it was, or if the
    /// place opens now.
    private func cover(_ now: MapCover, insteadOf former: MapCover) {
        let isOpening = former.openings != now.openings
        let isResized = former.size != now.size
        let byPerson = position.positionedByUser
        // A tap on a pin ends a drag, but the map can still be coming to rest.
        let isDragged = byPerson && motion.isMoving && !isOpening && !isResized
        var target = model.regionOnItsWay(byPerson: byPerson)
        // MapKit does not report the end of a move to where the map is already.
        if let goal = target, let shown = motion.shown?.region, MapFraming.isAt(goal, shown: shown) {
            model.mapMoved(to: shown, byPerson: false)
            target = model.regionOnItsWay(byPerson: false)
        }
        if isOpening {
            motion.mustUncover = true
        } else if !isDragged, let pin = model.openPlace?.coordinate, let shown = target ?? motion.shown?.region,
            MapFraming.isClear(pin, in: shown, of: former.edges, size: former.size)
        {
            motion.mustUncover = true
        }
        motion.noteChange(
            isResized: isResized, isOpening: isOpening, isAlone: target != nil,
            middle: motion.shown.flatMap { model.middleBeforeUncovering($0.region) })
        // A person's drag is left to end by itself, since a new position would stop it.
        if let shown = motion.shown, former.size.width > 0, target != nil || !isDragged {
            let kept = keep(shown.region, middle: motion.turn?.middle, from: former, to: now)
            let camera = MapFraming.camera(
                shown.camera, movedTo: kept.center, resizedFrom: former.size, to: now.size)
            motion.shown = MapShown(region: kept, camera: camera, size: now.size)
            // In one step with the edges and with no animation. On its own, a change of the edges
            // makes MapKit fit its last position again, at another zoom. After a turn that fit is
            // what keeps the zoom, since MapKit can still be at an earlier size when it takes this.
            withTransaction(\.disablesAnimations, true) {
                position = motion.isTurning ? .region(kept) : .camera(camera)
            }
            if target == nil {
                if isResized {
                    model.mapMoved(to: kept, byPerson: false)
                } else {
                    model.edgesChanged(from: shown.region, to: kept)
                }
                updateLevel()
            } else if !model.isFittingPlaces {
                target = target.map { keep($0, middle: nil, from: former, to: now) }
            }
        }
        clearedEdges = now.edges
        nudges += 1
        motion.settling?.cancel()
        let wasFitting = model.isFittingPlaces
        // A turn later, since MapKit does not animate a move set together with new edges.
        motion.settling = Task {
            // A fit that has ended by now may have moved on to the largest place.
            if let target, !wasFitting || model.isFittingPlaces { resume(target) }
            if motion.isTurning {
                hold { .camera($0.camera) }
                // The size and the edges change in steps as the device turns.
                try? await Task.sleep(for: .milliseconds(400))
                if !Task.isCancelled { hold { .region($0.region) } }
            }
            if motion.mustUncover, !Task.isCancelled { uncoverOpenPin(isOpening: isOpening) }
        }
    }

    /// Sets the view the map keeps through a turn again, unless something else has moved the map.
    /// MapKit can take a position before it has its new size, and then shows it at another zoom. It
    /// takes no position equal to the last, so each call in a turn needs the other form of it.
    private func hold(_ form: (MapShown) -> MapCameraPosition) {
        guard motion.isTurning, !position.positionedByUser, let shown = motion.shown else { return }
        position = form(shown)
    }

    /// The region that `shown` becomes at the same zoom. While the device turns, `middle` is the
    /// middle of the clear part before the turn.
    private func keep(
        _ shown: MKCoordinateRegion, middle: CLLocationCoordinate2D?, from former: MapCover, to now: MapCover
    ) -> MKCoordinateRegion {
        guard
            motion.keepsMiddle(isResized: former.size != now.size, isOpening: former.openings != now.openings)
        else {
            return MapFraming.region(shown, clearOf: former.edges, thenOf: now.edges, in: now.size)
        }
        var held = shown
        let clear = MapFraming.clearSize(of: now.size, edges: now.edges)
        held.center = model.middleAroundSelection(in: clear) ?? middle ?? shown.center
        return MapFraming.region(
            held, resizedFrom: MapFraming.clearSize(of: former.size, edges: former.edges), to: clear)
    }

    /// Sends the map on to a region it was on its way to.
    private func resume(_ target: MKCoordinateRegion) {
        guard model.region.map(MapArea.init) == MapArea(target) else {
            model.region = target
            return
        }
        // The model already holds it, so setting it there would start no move.
        motion.turn = nil
        withAnimation(moveAnimation) { position = .region(target) }
    }

    /// One of four places a third of a point apart, so more than one change before a layout still
    /// ends away from the start. Only up and down: a map off the screen's side edge by part of a
    /// point draws nothing in the side's safe area on a phone held sideways.
    private var nudge: CGSize {
        CGSize(width: 0, height: Double(nudges % 4) * 0.34)
    }

    /// The least space around the pins of a first view and around the open place's, on a map with
    /// `size` clear: room at the top for the row of controls, and at the foot for a name of one line
    /// above Apple's mark and legal link.
    private func pinMargins(in size: CGSize) -> EdgeInsets {
        let bottom = MapPinView.width + 28
        let halfPin = MapPinView.width / 2
        let top = min(controlReach + MapPinView.width, max(halfPin + 4, size.height - bottom))
        // With no room under the position button, the pin goes beside it.
        let besideButton = top < controlReach + halfPin ? Spacing.rowSideInset + minimumTapTarget : 0
        return EdgeInsets(
            top: top, leading: MapPinView.width, bottom: bottom, trailing: MapPinView.width + besideButton)
    }

    /// Moves the map just far enough for the open place's pin to be clear of what covers the map.
    /// `isOpening` is whether a person has just opened the place.
    private func uncoverOpenPin(isOpening: Bool) {
        motion.mustUncover = false
        // The model's region is behind the map while a drag comes to rest.
        let onItsWay = model.regionOnItsWay(byPerson: position.positionedByUser)
        guard let shown = onItsWay ?? motion.shown?.region, let pin = model.openPlace?.coordinate,
            let uncovered = MapFraming.region(
                shown, uncovering: pin, in: clearSize, margins: pinMargins(in: clearSize))
        else { return }
        if isOpening { model.region = uncovered } else { model.uncover(with: uncovered, from: shown) }
    }

    private var moveAnimation: Animation? {
        Motion.stateChange(phone: Motion.mapMove, reduceMotion: reduceMotion)
    }

    /// Groups the pins for the zoom the map shows. Call it only with the map at rest.
    private func updateLevel() {
        guard let shown = motion.shown?.region, clearSize.width > 0 else { return }
        level = MapFraming.level(of: shown, widthPt: clearSize.width)
    }

    /// Answers a tap that the map's own pins and ground do not take. `point` is measured from the
    /// corner of the whole map.
    private func tapPastEdges(at point: CGPoint) {
        let clear = CGRect(
            origin: CGPoint(x: clearedEdges.leading, y: clearedEdges.top),
            size: MapFraming.clearSize(of: motion.size, edges: clearedEdges))
        guard !clear.contains(point), let shown = motion.shown?.region else { return }
        if let pin = MapFraming.pin(at: point, among: pins, in: shown, clearOf: clearedEdges, size: motion.size) {
            select(pin)
        } else {
            onEmptyTap()
        }
    }

    private func select(_ pin: MapPin) {
        if pin.isGroup {
            model.region = MapFraming.region(splitting: pin.members, in: clearSize)
        } else {
            model.open(pin.id)
        }
    }

    /// The point of a pin's square that sits on its coordinate. Moving the whole annotation, rather
    /// than what it draws, keeps the button under the drawing.
    private func anchor(_ offset: PinOffset) -> UnitPoint {
        UnitPoint(x: 0.5 - offset.x / MapPinView.width, y: 0.5 - offset.y / MapPinView.width)
    }
}

/// What the pins depend on. A drag changes neither, so it makes no new groups.
private struct PinsInput: Equatable {
    let places: [PlaceOfRecordings]
    let level: Double?
}
