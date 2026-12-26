/*
Scan-to-Plan addition: "Can it get in?" in Workspace (PRD S8). Tap a placed machine, press the button, and it drives from a door to its spot
and back out, or stops where it gets stuck and the card says why. When another door works, the card offers that one.

The check is EquipmentTrip.swift. The app can't tell which doors lead outside, so you can always tap another one (the rings).
A visual aid from approximate scan geometry: flat floor, nothing about steps, slopes or floor strength. Not proof of clearance.
Looks and behaves like the plan player (PlanPlayer.swift) and uses its card.
*/

import RealityKit
import UIKit
import simd

/// Something that takes over the Workspace while it's open: only the room, one card, and what's playing
@MainActor protocol RoomPlayer: AnyObject {
    var card: PlanCard { get }
    var stageRoot: Entity { get }
    func tick(eye: SIMD3<Float>)
    func tapped(_ spot: SIMD2<Float>?)
}

@MainActor final class EquipmentTripPlayer: RoomPlayer {
    let card = PlanCard(), stageRoot = Entity()
    var onClose: (() -> Void)?
    var onMove: (() -> Void)?                                               // "Pick another spot"; nil = a finished room
    var machineId: String { machine.id }

    private let machine: EquipmentPlacement, others: [EquipmentPlacement], room: RoomLayout
    private let model: Entity, rings = Entity(), marks = Entity()
    private var door: Int
    private var trip: TripResult?, otherDoors: [Int]?                      // doors that do work, once this one doesn't. nil = still looking
    private var search: Task<Void, Never>?
    private var time = 0.0, leaving = false, playing = false, lastTick = 0.0, job = 0, ended = false
    private let slider = UISlider(), clock = PlanCard.text("0:00")
    private var playButton: UIButton?
    /// Short drives play in real time, long ones faster, so nobody waits half a minute
    private var rate: Double { min(max((trip?.duration ?? 0) / 8, 1), 4) }

    /// `near` = the room's way in; it starts with the closest door to it that leads out of the scan
    init?(machine: EquipmentPlacement, others: [EquipmentPlacement], room: RoomLayout, floorY: Float, near: SIMD2<Float>) {
        guard let spec = machine.spec, let travel = spec.configurations.first, !room.passages.isEmpty else { return nil }
        self.machine = machine; self.others = others; self.room = room
        let byDistance = room.passages.indices.sorted { RouteGrid.distance(from: near, to: room.passages[$0]) < RouteGrid.distance(from: near, to: room.passages[$1]) }
        door = byDistance.first { Self.leadsOut(room.passages[$0], room) } ?? byDistance[0]
        model = EquipmentModels.make(spec, travel)
        stageRoot.name = PlanStage.name
        stageRoot.position.y = floorY
        let goal = Entity()                                                 // where it should end up
        goal.addChild(EquipmentLayer.footprintOutline(travel, EquipmentLayer.okColor))
        goal.position = [machine.x, 0.03, machine.z]
        goal.orientation = simd_quatf(angle: machine.yaw, axis: [0, 1, 0])
        for e in [model, goal, rings, marks] { stageRoot.addChild(e) }
        slider.minimumTrackTintColor = .white
        slider.accessibilityLabel = "Time"
        slider.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.setPlaying(false); self.time = Double(self.slider.value); self.show()
        }, for: .valueChanged)
        clock.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        check()
    }

    deinit { search?.cancel() }

    /// One side of it has scanned floor and the other doesn't
    private static func leadsOut(_ d: Segment2D, _ room: RoomLayout) -> Bool {
        guard !room.floors.isEmpty, simd_distance(d.a, d.b) > 0.01 else { return false }
        let mid = (d.a + d.b) / 2, along = simd_normalize(d.b - d.a), out = SIMD2(-along.y, along.x) * 0.5
        let sides = [mid + out, mid - out].map { p in room.floors.contains { $0.contains(p) } }
        return sides[0] != sides[1]
    }

    private func middle(_ i: Int) -> SIMD2<Float> { (room.passages[i].a + room.passages[i].b) / 2 }
    private func width(_ i: Int) -> String { String(format: "%.2f m", (simd_distance(room.passages[i].a, room.passages[i].b) * 100 + 0.01).rounded(.down) / 100) }

    // MARK: Checking

    private func check() {
        job += 1
        let id = job, machine = machine, others = others, room = room, first = door, doors = room.passages.indices.map(middle)
        trip = nil; otherDoors = nil; ended = false; leaving = false; time = 0
        setPlaying(false)
        drawRings(); marks.children.removeAll()
        model.isEnabled = false
        card.fill([header, PlanCard.text("Looking for a way in…", color: .lightGray)])
        search?.cancel()
        search = Task.detached(priority: .userInitiated) { [weak self] in
            let trip = EquipmentTrip.check(machine, in: room, others: others, entrance: doors[first])
            await MainActor.run { self?.checked(id, trip) }
            switch trip.blockedBy { case nil, .spotDoesNotFit, .taller: return; default: break }      // no door helps with those
            var work: [Int] = []
            for i in doors.indices where i != first && !Task.isCancelled && EquipmentTrip.check(machine, in: room, others: others, entrance: doors[i]).arrives { work.append(i) }
            let found = work
            await MainActor.run { self?.foundDoors(id, found) }
        }
    }

    private func checked(_ id: Int, _ result: TripResult) {
        guard id == job else { return }
        trip = result
        drawRings(); drawMarks(result)
        model.isEnabled = true
        if result.path.count > 1 { play() } else { finish() }
    }

    private func foundDoors(_ id: Int, _ doors: [Int]) {
        guard id == job else { return }
        otherDoors = doors
        if ended { finish() }
    }

    // MARK: Playing

    private var header: UIView { PlanCard.header("Can the \(machine.name) get in?") { [weak self] in self?.onClose?() } }

    private func play() {
        guard let trip else { return }
        time = 0; ended = false
        slider.maximumValue = Float(trip.duration)
        let toggle = PlanCard.symbol("pause.fill", "Pause") { [weak self] in guard let self else { return }; self.setPlaying(!self.playing) }
        toggle.configuration?.background.backgroundColor = RouteLayer.routeColor
        toggle.configuration?.background.cornerRadius = 22
        playButton = toggle
        clock.widthAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        let controls = UIStackView(arrangedSubviews: [toggle, slider, clock])
        controls.spacing = 10; controls.alignment = .center
        card.fill([PlanCard.header(leaving ? "Driving back out" : "Driving in") { [weak self] in self?.onClose?() },
                   controls])
        setPlaying(true)
        show()
    }

    private func setPlaying(_ on: Bool) {
        playing = on
        lastTick = CACurrentMediaTime()
        playButton?.configuration?.image = UIImage(systemName: on ? "pause.fill" : "play.fill")
        playButton?.accessibilityLabel = on ? "Pause" : "Play"
    }

    private func show() {
        guard let trip else { return }
        let q = trip.pose(at: leaving ? trip.duration - time : time) ?? waiting(trip)
        model.position = [q.x, 0, q.z]
        model.orientation = simd_quatf(angle: q.yaw, axis: [0, 1, 0])
        slider.value = Float(time)
        clock.text = String(format: "%d:%02d", Int(time) / 60, Int(time) % 60)
    }

    /// No drive to show: it stands outside the door it can't use, or on the spot it doesn't fit in
    private func waiting(_ trip: TripResult) -> TripPose {
        let spot = TripPose(x: machine.x, z: machine.z, yaw: machine.yaw, time: 0)
        switch trip.blockedBy { case nil, .spotDoesNotFit, .taller: return spot; default: break }
        let d = room.passages[door], long = simd_distance(d.a, d.b), m = middle(door)
        guard long > 0.01, let c = machine.spec?.configurations.first else { return spot }
        let along = (d.b - d.a) / long
        var inward = SIMD2(-along.y, along.x)
        func inside(_ p: SIMD2<Float>) -> Bool { room.floors.contains { $0.contains(p) } }
        if inside(m + inward * 0.5) == inside(m - inward * 0.5) {                     // floor on both sides: come from the far side
            if simd_dot(SIMD2(machine.x, machine.z) - m, inward) < 0 { inward = -inward }
        } else if !inside(m + inward * 0.5) { inward = -inward }
        let at = m - inward * (c.maxX + 0.25)
        return TripPose(x: at.x, z: at.y, yaw: atan2(-inward.y, inward.x), time: 0)
    }

    func tick(eye: SIMD3<Float>) {
        let now = CACurrentMediaTime(), passed = min(now - lastTick, 0.1)
        lastTick = now
        guard playing, let trip else { return }
        time += passed * rate
        if time >= trip.duration { time = trip.duration; show(); setPlaying(false); finish(); return }
        show()
    }

    // MARK: How it ends

    private func finish() {
        guard let trip else { return }
        ended = true
        if trip.path.isEmpty { show() }
        var rows: [UIView], details: [UIView] = []
        if trip.arrives {
            rows = [PlanCard.header(leaving ? "It gets back out" : "It gets in") { [weak self] in self?.onClose?() }]
            details.append(PlanCard.pair(PlanCard.text("Door", .footnote, color: .lightGray), PlanCard.text(width(door), .footnote)))
            details.append(PlanCard.pair(PlanCard.text("Drive", .footnote, color: .lightGray), PlanCard.text("about \(Int(trip.duration.rounded())) s at 0.5 m/s, folded up", .footnote)))
            if trip.unknownDoorHeight { rows.append(PlanCard.text("The scan has no height for a door on the way: measure it.", color: .systemOrange)) }
            rows.append(PlanCard.button(leaving ? "Drive it in" : "Drive it back out", "arrow.uturn.left", main: true) { [weak self] in
                guard let self else { return }
                self.leaving.toggle(); self.play()
            })
        } else {
            var title = "It can't get in through this door"
            switch trip.blockedBy { case .spotDoesNotFit?: title = "It doesn't fit in that spot"; case .taller?: title = "It's too tall for this room"; default: break }
            rows = [PlanCard.header(title, color: .systemRed) { [weak self] in self?.onClose?() }, PlanCard.text(trip.blockedBy == .spotDoesNotFit ? "A wall, furniture or another machine is in the way there. The door isn't the problem." : trip.message)]
            if trip.path.count > 1 { rows.append(PlanCard.button("Watch again", "arrow.counterclockwise") { [weak self] in self?.play() }) }
            switch (trip.blockedBy, otherDoors) {
            case (.spotDoesNotFit, _): if let onMove { rows.append(PlanCard.button("Pick another spot", "arrow.up.and.down.and.arrow.left.and.right", main: true) { onMove() }) }
            case (.taller, _): break
            case (_, nil): rows.append(PlanCard.text("Trying the other doors…", color: .lightGray))
            case (_, let doors?) where doors.isEmpty: rows.append(PlanCard.text("None of the \(room.passages.count) doors and openings in this scan work for this spot.", color: .lightGray))
            case (_, let doors?):
                for i in doors.prefix(2) {
                    rows.append(PlanCard.button("Try the \(width(i)) door", "door.left.hand.open", main: i == doors[0]) { [weak self] in self?.use(i) })
                }
            }
        }
        if room.passages.count > 1, trip.blockedBy != .spotDoesNotFit { rows.append(PlanCard.text("Each ring on the floor is a door. Tap one to use it.", .footnote, color: .lightGray)) }
        details.append(PlanCard.text("It treats the floor as flat. Steps, slopes and floor strength are not checked.", .footnote, color: .lightGray))
        rows.append(PlanCard.more("Estimate, not proof that it fits", details))
        card.fill(rows, alarm: !trip.arrives)
    }

    private func use(_ i: Int) { door = i; check() }

    /// A tap near a door's ring picks that door
    func tapped(_ spot: SIMD2<Float>?) {
        guard let spot, trip != nil, let i = room.passages.indices.min(by: { simd_distance(middle($0), spot) < simd_distance(middle($1), spot) }),
              simd_distance(middle(i), spot) < 0.8, i != door else { return }
        use(i)
    }

    // MARK: On the floor

    private func drawRings() {
        rings.children.removeAll()
        for i in room.passages.indices {
            let chosen = i == door, color = chosen ? (trip.map { $0.arrives ? EquipmentLayer.okColor : EquipmentLayer.issueColor } ?? RouteLayer.routeColor) : EquipmentModels.color(0.95, 0.95, 0.97), m = middle(i)
            for k in 0..<20 {
                let a = Float(k) / 20 * 2 * .pi, r: Float = chosen ? 0.36 : 0.24
                let dash = EquipmentModels.box([r * 0.34, 0.03, chosen ? 0.07 : 0.045], at: [m.x + cos(a) * r, 0.04, m.y + sin(a) * r], color)
                dash.orientation = simd_quatf(angle: -a + .pi / 2, axis: [0, 1, 0])
                rings.addChild(dash)
            }
        }
    }

    /// The way it drives, and what stops it in red
    private func drawMarks(_ trip: TripResult) {
        marks.children.removeAll()
        var last: SIMD2<Float>?
        for q in trip.path {
            let p = SIMD2(q.x, q.z)
            if let last, simd_distance(last, p) < 0.25 { continue }
            last = p
            marks.addChild(EquipmentModels.box([0.09, 0.02, 0.09], at: [p.x, 0.035, p.y], RouteLayer.routeColor))
        }
        guard case .object(let i)? = trip.blockedBy, room.objects.indices.contains(i) else { return }
        let o = room.objects[i], tall = o.top.isFinite ? o.top : 1
        let block = EquipmentModels.box([o.halfWidth * 2 + 0.04, tall + 0.04, o.halfDepth * 2 + 0.04], at: [o.center.x, tall / 2, o.center.y], EquipmentLayer.issueColor)
        block.orientation = simd_quatf(angle: atan2(-o.axisX.y, o.axisX.x), axis: [0, 1, 0])
        marks.addChild(block)
    }
}
