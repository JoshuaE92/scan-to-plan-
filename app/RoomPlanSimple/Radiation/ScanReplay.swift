/*
Scan-to-Plan addition: the first time a room opens, Poppy turns into a drone, flies the way the scan was really made, and the room
builds up where they look. Then they fly back to the menu and are Poppy again.

The way is the scan's own (the survey's reading positions, which follow scan_path.csv). Where it looks comes from the saved photos
(keyframes.json). Older scans have none: then we assume the camera looked where it was going. The drone stands for the robot that would
carry the sensor: here a person walked it with a phone. It plays by itself once per room, about 11 seconds, any button ends it, and the
room's menu plays it again. The line itself stays available under Layers, Walk path.

How the room builds up: every box of the room (RoomModelBuilder) is cut into tiles. ScanGaze says when the scan first saw each tile.
A new tile grows in cyan, then joins its own box in the box's real color. At the end each box gets its original mesh back, so nothing
about the finished room is different. The heat map, tags, equipment and route fade in after that: they're made from the whole scan.
*/

import RealityKit
import UIKit
import simd

@MainActor final class ScanReplay {
    static let seconds = 7.0                              // the scan itself. Before it: up, folding into a drone, flying there. After it: the same backwards
    private static let rises = 0.5, folds = 0.8, flies = 1.0, before = rises + folds + flies, after = flies + folds
    let root = Entity()
    var onEnd: (() -> Void)?
    private let gaze: ScanGaze, floorY: Float, points: [SIMD3<Float>], along: [Float]
    private var line: [ModelEntity] = [], since: Double?, readySince: Double?, now: (point: SIMD3<Float>, look: SIMD3<Float>)
    private weak var content: Entity?
    private var pieces: [Piece] = [], lastBuild = -1.0, isReady = false
    private var hidden: [Entity] = []                     // iOS 17 only, see hideLayers
    private let fresh = ModelEntity()                     // the tiles that are growing right now, all in one mesh

    init?(_ readings: [Reading], in content: Entity, floorY: Float, layout: RoomLayout?, photos: [KeyframeLookup.Frame]) {
        // Every 15 cm is enough: a hand-held phone wobbles. But standing still and turning around counts too: every 2 seconds
        var kept: [Reading] = []
        for r in readings { if let last = kept.last, simd_distance(last.position, r.position) < 0.15, r.timestamp - last.timestamp < 2 { continue }; kept.append(r) }
        points = kept.map(\.position)
        guard points.count > 4 else { return nil }
        gaze = ScanGaze(points: points, times: kept.map(\.timestamp), frames: photos)
        var far: [Float] = [0]
        for (a, b) in zip(points, points.dropFirst()) { far.append(far.last! + max(simd_distance(a, b), 0.02)) }
        along = far
        self.floorY = floorY
        now = (points[0], gaze.looks[0])
        root.name = "ScanReplay"
        let mesh = MeshResource.generateBox(size: 1), paint = UnlitMaterial(color: SurveyLayer.trailColor)
        for (a, b) in zip(points, points.dropFirst()) {
            let piece = ModelEntity(mesh: mesh, materials: [paint]), way = b - a, length = simd_length(way)
            piece.position = (a + b) / 2; piece.scale = [0.05, 0.05, length + 0.02]
            if length > 1e-4 { piece.orientation = simd_quatf(from: [0, 0, 1], to: way / length) }
            piece.isEnabled = false
            root.addChild(piece); line.append(piece)
        }
        RoomModelBuilder.setDrawOrder(fresh, 10_000)
        root.addChild(fresh)
        self.content = content
        let times = along.map { Self.time(at: $0 / far.last!) }
        for case let box as ModelEntity in content.children {
            guard let model = box.model, box.children.isEmpty else { continue }
            pieces.append(Piece(box, model))
            box.model = nil
        }
        hideLayers(0)

        // Thousands of tiles against hundreds of stops takes up to a second: not on the main thread, or the camera picture would freeze
        let spots = pieces.map(\.spots), gaze = gaze
        Task.detached(priority: .userInitiated) { [weak self] in
            let seen = spots.map { $0.map { p -> Double in
                let first = gaze.firstSeen(p, room: layout)
                return times[first.stop] + 0.12 * Double(min(first.distance, 5))       // close ones first, so the room fills outward from the drone
            } }
            await self?.start(seen)
        }
    }

    private func start(_ seen: [[Double]]) {
        guard pieces.count == seen.count else { return }                               // it was ended already
        for k in pieces.indices { pieces[k].sort(by: seen[k]) }
        isReady = true
    }

    /// The room's part, every frame. The clock starts when Poppy is on the screen, or after a second without them
    func tick(_ time: Double) {
        guard isReady else { return }
        if readySince == nil { readySince = time }
        if since == nil, time - readySince! > 1 { since = time }
        guard let since else { return }
        let all = time - since, t = all - Self.before
        guard t < Self.seconds + Self.after else { end(); return }
        guard t > 0 else { return }
        let s = Float(min(t / Self.seconds, 1)), eased = s * s * (3 - 2 * s), far = along.last! * eased
        let i = min(max((along.firstIndex { $0 > far } ?? along.count) - 1, 0), points.count - 2)
        let part = min((far - along[i]) / max(along[i + 1] - along[i], 1e-4), 1)
        for (k, piece) in line.enumerated() where !piece.isEnabled && k < i { piece.isEnabled = true }
        if s >= 1 { line.last?.isEnabled = true }
        now = (points[i] + (points[i + 1] - points[i]) * part + [0, 0.02 * sin(Float(t) * 7), 0], simd_normalize(now.look + (gaze.looks[i] - now.look) * 0.15 + [0, 1e-4, 0]))
        build(t)
        hideLayers(Float(min(max((t - Self.seconds - 0.8) / 0.8, 0), 1)))
    }

    /// Poppy's part, every frame (RoomGuide.tick). `menu` = their place on the screen, `comesUp` = they weren't there yet
    func pose(_ figure: PersonFigure, _ form: DroneForm, menu: Transform, eye: SIMD3<Float>, comesUp: Bool, time: Double) {
        if since == nil, isReady { since = comesUp ? time : time - Self.rises }
        let all = since.map { time - $0 } ?? 0, back = all - Self.before - Self.seconds
        func onMenu(_ drone: Float, turned: Float, up: Float = 1) {
            var spot = menu
            spot.translation -= menu.rotation.act([0, 1, 0]) * (PersonFigure.height * menu.scale.x * 1.1 * (1 - up))
            figure.stand(on: spot, time: time, cheer: 0, wave: 0)
            form.set(drone, time: time)
            figure.float.orientation = simd_quatf(angle: turned * 2 * .pi, axis: [0, 1, 0])      // once around while they change
        }
        // In the room it's the helmet that flies along the scan's line, so the feet they no longer have are below it
        let size: Float = 1.25, there = Transform(scale: SIMD3(repeating: size), rotation: simd_quatf(angle: 0, axis: [0, 1, 0]),
                                                  translation: now.point - [0, floorY + PersonFigure.helmetY * size, 0])
        if all < Self.rises { onMenu(0, turned: 0, up: comesUp ? Flight.smooth(Float(all / Self.rises)) : 1); return }
        if all < Self.rises + Self.folds { let s = Flight.smooth(Float((all - Self.rises) / Self.folds)); onMenu(s, turned: s); return }
        if back >= Self.flies { let s = Flight.smooth(Float((back - Self.flies) / Self.folds)); onMenu(1 - s, turned: s); return }
        if all < Self.before {
            let s = Float((all - Self.rises - Self.folds) / Self.flies), leg = Flight.leg(s, from: menu, to: there, eye: eye)
            figure.fly(through: leg.now, ahead: s < 0.6 ? leg.ahead : now.look, time: time)
            form.set(1, time: time)
        } else if back < 0 {
            figure.fly(through: there, ahead: now.look, time: time)
            form.set(1, time: time, look: now.look, beam: true)
        } else {
            let leg = Flight.leg(Float(back / Self.flies), from: there, to: menu, eye: eye)
            figure.fly(through: leg.now, ahead: leg.ahead, time: time)
            form.set(1, time: time)
        }
    }

    func end() {
        guard root.parent != nil else { return }
        root.removeFromParent()
        for piece in pieces { piece.box.model = piece.whole }
        pieces = []
        hideLayers(1)
        onEnd?(); onEnd = nil
    }

    // MARK: - The room building up

    /// One box of the room, cut into tiles that are sorted by when they were seen
    @MainActor private struct Piece {
        struct Tile { var at = 0.0; let center: SIMD3<Float>, u: SIMD3<Float>, v: SIMD3<Float> }      // u and v: from the center to two of its sides
        static let size: Float = 0.4
        let box: ModelEntity, whole: ModelComponent
        private(set) var tiles: [Tile] = [], spots: [SIMD3<Float>] = []      // spots: the tiles' centers in the scan's meters
        var joined = 0                                    // how many tiles the box has now

        init(_ box: ModelEntity, _ model: ModelComponent) {
            self.box = box; whole = model
            let half = model.mesh.bounds.extents / 2, matrix = box.transform.matrix
            for axis in 0..<3 { for side: Float in [1, -1] {
                // u x v points out of the box, which makes the outside the visible side
                let a = (axis + (side > 0 ? 1 : 2)) % 3, b = (axis + (side > 0 ? 2 : 1)) % 3
                let columns = max(Int((half[a] * 2 / Self.size).rounded(.up)), 1), rows = max(Int((half[b] * 2 / Self.size).rounded(.up)), 1)
                var u = SIMD3<Float>.zero, v = SIMD3<Float>.zero
                u[a] = half[a] / Float(columns); v[b] = half[b] / Float(rows)
                for c in 0..<columns { for r in 0..<rows {
                    var p = SIMD3<Float>.zero
                    p[axis] = half[axis] * side
                    p[a] = -half[a] + u[a] * Float(2 * c + 1); p[b] = -half[b] + v[b] * Float(2 * r + 1)
                    let q = matrix * SIMD4(p, 1)
                    tiles.append(Tile(center: p, u: u, v: v)); spots.append(SIMD3(q.x, q.y, q.z))
                } }
            } }
        }

        mutating func sort(by seen: [Double]) {
            for i in tiles.indices { tiles[i].at = seen[i] }
            tiles.sort { $0.at < $1.at }
        }
    }

    private static let grows = 0.35                       // seconds a tile takes to reach its size

    private func build(_ t: Double) {
        let joinNow = t - lastBuild > 0.08                // a box's mesh is made anew when it gets tiles: 12 times a second is plenty
        if joinNow { lastBuild = t }
        var growing: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = []
        for k in pieces.indices {
            let piece = pieces[k]
            var joined = piece.joined
            if joinNow {
                while joined < piece.tiles.count, piece.tiles[joined].at + Self.grows <= t { joined += 1 }
                if joined > piece.joined {
                    if joined == piece.tiles.count { piece.box.model = piece.whole }
                    else if let mesh = Self.mesh(piece.tiles[..<joined].map { ($0.center, $0.u, $0.v) }) { piece.box.model = ModelComponent(mesh: mesh, materials: piece.whole.materials) }
                    pieces[k].joined = joined
                }
            }
            guard joined < piece.tiles.count, piece.tiles[joined].at < t else { continue }
            let box = piece.box.transform
            for tile in piece.tiles[joined...] {
                guard tile.at < t else { break }
                let x = Float(min((t - tile.at) / Self.grows, 1)), scale = x * (2 - x)
                growing.append((box.translation + box.rotation.act(tile.center), box.rotation.act(tile.u) * scale, box.rotation.act(tile.v) * scale))
            }
        }
        fresh.model = Self.mesh(growing).map { ModelComponent(mesh: $0, materials: [Self.glow(0.75)]) }
    }

    /// Flat tiles, each given by its center and the way to two of its sides. nil if there are none
    private static func mesh(_ tiles: [(center: SIMD3<Float>, u: SIMD3<Float>, v: SIMD3<Float>)]) -> MeshResource? {
        guard !tiles.isEmpty else { return nil }
        var positions: [SIMD3<Float>] = [], indices: [UInt32] = []
        positions.reserveCapacity(tiles.count * 4); indices.reserveCapacity(tiles.count * 6)
        for (c, u, v) in tiles {
            let n = UInt32(positions.count)
            positions += [c - u - v, c + u - v, c + u + v, c - u + v]
            indices += [n, n + 1, n + 2, n, n + 2, n + 3]
        }
        var descriptor = MeshDescriptor(name: "ScanTiles")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }

    fileprivate static func glow(_ opacity: Float) -> UnlitMaterial {
        var material = UnlitMaterial(color: SurveyLayer.trailColor)
        material.blending = .transparent(opacity: .init(floatLiteral: opacity))
        return material
    }

    /// Everything in the room that isn't the scan itself. Asked every frame, because tags can arrive meanwhile
    private func hideLayers(_ opacity: Float) {
        guard let content else { return }
        let boxes = Set(pieces.map { ObjectIdentifier($0.box) })
        for child in content.children where child !== root && child.name != RoomGuide.name && !boxes.contains(ObjectIdentifier(child)) {
            if #available(iOS 18.0, *) {
                if opacity < 1 { child.components.set(OpacityComponent(opacity: opacity)) } else { child.components.remove(OpacityComponent.self) }
            } else if opacity < 0.5, child.isEnabled {        // iOS 17 can't fade them: hidden, then there
                child.isEnabled = false
                hidden.append(child)
            }
        }
        if opacity >= 0.5 { hidden.forEach { $0.isEnabled = true }; hidden = [] }      // only what we hid: a layer that was off stays off
    }

    // MARK: - Small helpers

    /// When the drone has flown this part (0...1) of the way: the easing in tick(), backwards
    private static func time(at part: Float) -> Double {
        seconds * (0.5 - sin(asin(1 - 2 * Double(min(max(part, 0), 1))) / 3))
    }
}

/// Poppy as a drone: the body and the hands fold up into the helmet, and four rotors come out of it. The eyes stay, so it's still them
@MainActor final class DroneForm {
    private let figure: PersonFigure, frame = Entity(), beam: ModelEntity?
    private var blades: [Entity] = []
    private(set) var amount: Float = 0                    // 0 = Poppy, 1 = the drone

    init(_ figure: PersonFigure) {
        self.figure = figure
        let gray = EquipmentModels.color(0.55, 0.57, 0.62), dark = EquipmentModels.color(0.16, 0.17, 0.20)
        for (x, z) in [(1, 1), (-1, 1), (-1, -1), (1, -1)] as [(Float, Float)] {
            let arm = EquipmentModels.box([0.035, 0.035, 0.46], at: [x * 0.24, 0.08, z * 0.24], gray)
            arm.orientation = simd_quatf(angle: atan2(x, z), axis: [0, 1, 0])
            let blade = EquipmentModels.box([0.36, 0.014, 0.05], at: [x * 0.38, 0.13, z * 0.38], dark)
            frame.addChild(arm); frame.addChild(blade); blades.append(blade)
        }
        beam = Self.makeBeam()
        if let beam { beam.orientation = simd_quatf(angle: .pi / 2, axis: [0, 1, 0]); beam.position = [0.2, 0, 0]; beam.isEnabled = false; frame.addChild(beam) }
        frame.isEnabled = false
        figure.head.addChild(frame)
    }

    /// Call after the figure's own pose, every frame: that pose puts the parts back where they belong first
    func set(_ new: Float, time: Double, look: SIMD3<Float>? = nil, beam shines: Bool = false) {
        amount = new
        let left = max(1 - new, 0.001), middle = PersonFigure.helmetY
        frame.isEnabled = new > 0.001
        frame.scale = SIMD3(repeating: max(new, 0.001))
        beam?.isEnabled = shines
        figure.body.scale = SIMD3(repeating: left)
        figure.body.position.y = middle * (1 - left)
        for hand in figure.hands {
            hand.scale = SIMD3(repeating: left)
            hand.position = [0, middle, 0] + (hand.position - [0, middle, 0]) * left
        }
        if new >= 1 { for part in [figure.body] + figure.hands { part.isEnabled = false } }
        guard new > 0.001 else { return }
        let level = simd_quatf(angle: 0, axis: [0, 1, 0])
        figure.float.orientation = simd_slerp(figure.float.orientation, level, new)
        // Nods to where it looks, but never more than 50 degrees, so it doesn't fly on its nose
        let nod = look.map { min(max(atan2($0.y, simd_length(SIMD2($0.x, $0.z))), -0.87), 0.87) } ?? 0
        figure.head.orientation = simd_slerp(figure.head.orientation, simd_quatf(angle: nod, axis: [0, 0, 1]), new)
        let t = Float(time.truncatingRemainder(dividingBy: 10))
        for (k, b) in blades.enumerated() { b.orientation = simd_quatf(angle: t * 31 * (k % 2 == 0 ? 1 : -1), axis: [0, 1, 0]) }
    }

    /// What the camera sees, as a faint cone along +z
    private static func makeBeam() -> ModelEntity? {
        let far: Float = 1.5, w: Float = 0.75, h: Float = 0.55
        let corners: [SIMD3<Float>] = [[-w, -h, far], [w, -h, far], [w, h, far], [-w, h, far]]
        var descriptor = MeshDescriptor(name: "ScanBeam")
        descriptor.positions = MeshBuffers.Positions([.zero] + corners)
        descriptor.primitives = .triangles((0..<4).flatMap { k -> [UInt32] in let a = UInt32(k + 1), b = UInt32((k + 1) % 4 + 1); return [0, a, b, 0, b, a] })
        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return nil }
        let beam = ModelEntity(mesh: mesh, materials: [ScanReplay.glow(0.22)])
        RoomModelBuilder.setDrawOrder(beam, 10_001)
        return beam
    }
}
