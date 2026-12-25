/*
Scan-to-Plan addition: what "Play the plan" looks like in 3D. A simulated person who walks, the pole, the source and the lead container,
built from simple shapes in code like the equipment (EquipmentModels.swift), so the phone and the Mac preview share them.

The person is an average adult, all ESTIMATES: 1.75 m tall, 0.5 m wide at the shoulders (the simulation keeps the same 0.25 m to each
side free), a step of about 0.45 m at a slow 0.5 m/s and longer when faster. The legs move with the DISTANCE walked, not with time,
so the feet stay nearly put (a few cm of drift per step). One knee bends while that leg swings forward, and the hips drop a little when the legs are apart.

Local frame: origin on the floor between the feet, +x = forward, +y = up, +z = their right.
*/

import RealityKit
import simd

@MainActor final class PersonFigure {
    static let height: Float = 1.75, leg: Float = 0.86                      // ESTIMATES: overall height, hip to sole
    let root = Entity()
    private let hips = Entity(), legs: [Entity], knees: [Entity], arms: [Entity], elbows: [Entity]
    private let suit: [ModelEntity]
    private let pole: ModelEntity
    private let normal: EquipmentColor
    private var alarmed = false

    /// `stripe` = the color that tells people apart
    init(stripe: EquipmentColor) {
        let yellow = EquipmentModels.color(0.97, 0.78, 0.16), shade = EquipmentModels.color(0.86, 0.66, 0.10), dark = EquipmentModels.color(0.16, 0.18, 0.21), skin = EquipmentModels.color(0.80, 0.60, 0.46)
        normal = yellow
        root.addChild(hips); hips.position.y = Self.leg
        var parts: [ModelEntity] = []
        func soft(_ size: SIMD3<Float>, _ at: SIMD3<Float>, _ c: EquipmentColor, into e: Entity, round: Float = 0.05) -> ModelEntity {
            let m = ModelEntity(mesh: .generateBox(size: size, cornerRadius: min(round, size.min() / 2 * 0.98)), materials: [PlanFigures.finish(c)])
            m.position = at; e.addChild(m); return m
        }
        parts.append(soft([0.24, 0.20, 0.34], [0, 0.04, 0], yellow, into: hips))
        parts.append(soft([0.25, 0.46, 0.34], [0, 0.33, 0], yellow, into: hips, round: 0.09))
        _ = soft([0.262, 0.07, 0.352], [0, 0.36, 0], stripe, into: hips, round: 0.03)
        parts.append(soft([0.13, 0.12, 0.13], [0, 0.60, 0], shade, into: hips, round: 0.04))
        // Head: hood, face, mask
        parts.append(soft([0.23, 0.27, 0.22], [0, 0.755, 0], yellow, into: hips, round: 0.10))
        _ = soft([0.05, 0.13, 0.15], [0.10, 0.775, 0], skin, into: hips, round: 0.02)
        _ = soft([0.07, 0.07, 0.11], [0.115, 0.715, 0], dark, into: hips, round: 0.03)
        var legs: [Entity] = [], knees: [Entity] = [], arms: [Entity] = [], elbows: [Entity] = []
        for side: Float in [-1, 1] {
            let hip = Entity(), knee = Entity()
            hip.position = [0, 0, side * 0.095]; hips.addChild(hip); legs.append(hip)
            parts.append(soft([0.15, 0.46, 0.15], [0, -0.21, 0], shade, into: hip, round: 0.06))
            knee.position = [0, -0.42, 0]; hip.addChild(knee); knees.append(knee)
            parts.append(soft([0.13, 0.40, 0.13], [0, -0.18, 0], shade, into: knee, round: 0.05))
            _ = soft([0.27, 0.09, 0.11], [0.05, -0.395, 0], dark, into: knee, round: 0.03)
            let shoulder = Entity(), elbow = Entity()
            shoulder.position = [0, 0.50, side * 0.195]; hips.addChild(shoulder); arms.append(shoulder)
            parts.append(soft([0.11, 0.32, 0.10], [0, -0.14, 0], shade, into: shoulder, round: 0.045))
            elbow.position = [0, -0.28, 0]; shoulder.addChild(elbow); elbows.append(elbow)
            parts.append(soft([0.095, 0.27, 0.09], [0, -0.12, 0], shade, into: elbow, round: 0.04))
            _ = soft([0.09, 0.10, 0.09], [0, -0.28, 0], dark, into: elbow, round: 0.04)
        }
        self.legs = legs; self.knees = knees; self.arms = arms; self.elbows = elbows; suit = parts
        pole = EquipmentModels.box([1, 0.028, 0.028], at: .zero, EquipmentModels.color(0.45, 0.48, 0.52))
        pole.isEnabled = false
    }

    /// The pole is in room coordinates, so it goes next to the figure and not inside it
    var poleEntity: Entity { pole }

    /// How far one full cycle (two steps) takes them at this speed. ESTIMATE
    static func stride(at speed: Float) -> Float { 0.6 + 0.6 * max(speed, 0.2) }

    /// `at` = spot on the floor (scan frame), `heading` = the way they face, `walked` = meters so far, `speed` = m/s now (0 = standing),
    /// `poleTo` = the far end of the pole while they handle the source
    func pose(at p: SIMD3<Float>, heading: SIMD2<Float>, walked: Float, speed: Float, poleTo end: SIMD3<Float>?, busy: Float = 0) {
        root.position = p
        let yaw = atan2(-heading.y, heading.x), turn = simd_quatf(angle: yaw, axis: [0, 1, 0])
        root.orientation = turn
        let moving: Float = speed > 0.05 ? 1 : 0, stride = Self.stride(at: speed)
        let swing = asin(min(stride / 4 / Self.leg, 0.6)) * moving, phase = walked / stride * 2 * .pi
        for (i, side) in [Float(0), .pi].enumerated() {
            let s = sin(phase + side)
            legs[i].orientation = simd_quatf(angle: swing * s, axis: [0, 0, 1])
            knees[i].orientation = simd_quatf(angle: -1.0 * moving * max(cos(phase + side), 0) * min(swing / 0.27, 1.4), axis: [0, 0, 1])       // bent while this leg swings forward
        }
        hips.position.y = Self.leg * cos(swing * abs(sin(phase)))
        // Lean in a little while working
        hips.orientation = simd_quatf(angle: end != nil && moving == 0 ? -0.14 : -0.03 * moving, axis: [0, 0, 1])
        guard let end else {
            pole.isEnabled = false
            for (i, side) in [Float(0), .pi].enumerated() {                 // arms swing against the legs
                arms[i].orientation = simd_quatf(angle: -swing * 0.9 * sin(phase + side), axis: [0, 0, 1])
                elbows[i].orientation = simd_quatf(angle: 0.25 * moving + 0.08, axis: [0, 0, 1])
            }
            return
        }
        // Both hands on the pole, on the side the source is
        let local = turn.inverse.act(end - p), behind = local.x < 0
        let grip = p + turn.act([behind ? -0.05 : 0.27, 0.98 + 0.02 * sin(busy * 5), (behind ? 0.24 : 0.06) * (local.z >= 0 ? 1 : -1)])
        let d = end - grip, length = max(simd_length(d), 0.01)
        let butt = grip - d / length * 0.35
        // Hands on the pole: both when it is in front, the near one when it trails behind
        for i in 0..<2 {
            let near = (i == 1) == (local.z >= 0)
            guard !behind || near else {
                arms[i].orientation = simd_quatf(angle: -swing * 0.9 * sin(phase + (i == 0 ? 0 : .pi)), axis: [0, 0, 1]); elbows[i].orientation = simd_quatf(angle: 0.3, axis: [0, 0, 1]); continue
            }
            hold(i, turn.inverse.act(grip + d / length * (near ? 0.12 : -0.08) - p))
        }
        pole.isEnabled = true
        pole.scale = [length + 0.35, 1, 1]; pole.position = (butt + end) / 2
        pole.orientation = simd_quatf(from: [1, 0, 0], to: d / length)
    }

    /// Bend one arm so its hand reaches a point (in the figure's own frame): two equal bones, so the elbow angle follows from the distance
    private func hold(_ i: Int, _ target: SIMD3<Float>) {
        let bone: Float = 0.28, to = hips.orientation.inverse.act(target - hips.position) - arms[i].position
        let far = min(max(simd_length(to), 0.08), bone * 1.98), bend = acos(far / 2 / bone)
        arms[i].orientation = simd_quatf(from: [0, -1, 0], to: simd_normalize(to)) * simd_quatf(angle: -bend, axis: [0, 0, 1])
        elbows[i].orientation = simd_quatf(angle: 2 * bend, axis: [0, 0, 1])
    }

    func alarm(_ on: Bool) {
        guard on != alarmed else { return }
        alarmed = on
        for m in suit {
            m.model?.materials = [PlanFigures.finish(on ? EquipmentModels.color(0.88, 0.16, 0.13) : normal)]
        }
    }
}

enum PlanFigures {
    /// How a color becomes a surface. Flat (unlit) like the rest of the app; the Mac preview swaps in one that takes light
    @MainActor static var finish: (EquipmentColor) -> any RealityKit.Material = { EquipmentModels.material($0) }

    /// A lead container on a small cart, 0.6 m wide like in the simulation. `lid` is a child, so it can be lifted off
    @MainActor static func container() -> (root: Entity, lid: Entity) {
        let root = Entity(), lid = Entity(), lead = EquipmentModels.color(0.27, 0.38, 0.62), rim = EquipmentModels.color(0.18, 0.26, 0.45), dark = EquipmentModels.color(0.15, 0.16, 0.18)
        func drum(_ r: Float, _ h: Float, _ y: Float, _ c: EquipmentColor, _ into: Entity) {
            let e = EquipmentModels.cylinderZ(radius: r, length: h, at: [0, y, 0], c)
            e.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0]) * e.orientation
            into.addChild(e)
        }
        root.addChild(EquipmentModels.box([0.60, 0.05, 0.60], at: [0, 0.14, 0], dark))
        for x: Float in [-0.22, 0.22] { for z: Float in [-0.24, 0.24] { root.addChild(EquipmentModels.cylinderZ(radius: 0.06, length: 0.04, at: [x, 0.06, z], dark)) } }
        drum(0.25, 0.42, 0.375, lead, root); drum(0.262, 0.05, 0.56, rim, root); drum(0.15, 0.01, 0.588, dark, root)
        drum(0.262, 0.07, 0, rim, lid); drum(0.05, 0.05, 0.055, dark, lid)
        root.addChild(lid)
        return (root, lid)
    }

    /// The source: tiny in reality, drawn as a glowing 12 cm ball so it can be seen
    @MainActor static func source() -> Entity {
        let e = ModelEntity(mesh: .generateSphere(radius: 0.06), materials: [EquipmentModels.material(EquipmentModels.color(1, 0.25, 0.12))])
        for (r, o) in [(Float(0.12), Float(0.30)), (0.2, 0.12)] {
            var m = EquipmentModels.material(EquipmentModels.color(1, 0.35, 0.10))
            m.blending = .transparent(opacity: .init(floatLiteral: o))
            e.addChild(ModelEntity(mesh: .generateSphere(radius: r), materials: [m]))
        }
        return e
    }
}
