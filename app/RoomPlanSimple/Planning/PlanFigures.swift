/*
Scan-to-Plan addition: what "Play the plan" looks like in 3D: the crew, the pole, the source and the lead container.
Built from simple shapes in code like the equipment (EquipmentModels.swift), so the phone and the Mac preview share them.

The crew looks like the teammates in the live workspace (LiveFigure in LiveUI.swift): a white helmet, flat underneath, with a dark visor,
over a cup-shaped body with a lit rim, in that person's color (PebbleShape). Poppy, the robot who works with you (RoomGuide.swift), is the
same figure plus a speaker on the chest. Named after the Poppy, an early radiation detector named for the pops from its speaker. They still stand for PEOPLE: they take dose. Two things tell them apart from a live
teammate: they stay just above the floor (with a shadow under them) and they have eyes and hands.
As tall as a person (about 1.65 m) and 0.6 m wide at the helmet; the simulation keeps 0.25 m to each side free. Sizes are ESTIMATES.

Local frame: origin on the floor under them, +x = forward, +y = up, +z = their right.
*/

import CoreGraphics
import Foundation
import RealityKit
import simd

/// The outlines of the robot, shared with the live teammates. Meters; the helmet's heights are from the middle of the head
enum PebbleShape {
    typealias Outline = [(r: Float, y: Float)]                              // radius and height, top to bottom
    static let helmet = smooth([(0, 0.268), (0.13, 0.25), (0.25, 0.17), (0.318, 0.02), (0.326, -0.13), (0.285, -0.225), (0.17, -0.245), (0, -0.235)])
    static let cup = smooth([(0, 1.04), (0.16, 1.05), (0.27, 1.065), (0.296, 1.0), (0.298, 0.86), (0.265, 0.64), (0.19, 0.46), (0.09, 0.372), (0, 0.36)])
    static let rim: Outline = (0...12).map { let a = Float($0) / 12 * 2 * .pi; return (r: 0.292 + 0.013 * cos(a), y: 1.035 - 0.013 * sin(a)) }

    /// A smooth line through the points (Catmull-Rom)
    private static func smooth(_ p: Outline, steps: Int = 7) -> Outline {
        var out: Outline = []
        for i in 0..<(p.count - 1) {
            let a = p[max(i - 1, 0)], b = p[i], c = p[i + 1], d = p[min(i + 2, p.count - 1)]
            func at(_ t: Float, _ a: Float, _ b: Float, _ c: Float, _ d: Float) -> Float {
                let v0 = (c - a) / 2, v1 = (d - b) / 2, t2 = t * t, t3 = t2 * t
                return (2 * b - 2 * c + v0 + v1) * t3 + (3 * c - 3 * b - 2 * v0 - v1) * t2 + v0 * t + b
            }
            for k in 0..<steps { let t = Float(k) / Float(steps); out.append((r: max(at(t, a.r, b.r, c.r, d.r), 0), y: at(t, a.y, b.y, c.y, d.y))) }
        }
        out.append(p[p.count - 1])
        return out
    }

    /// How wide the side is at height `y`: the widest crossing, so the flat top or bottom doesn't count
    static func radius(_ outline: Outline, at y: Float) -> Float {
        var widest: Float = 0
        for (a, b) in zip(outline, outline.dropFirst()) where min(a.y, b.y) <= y && y <= max(a.y, b.y) {
            widest = max(widest, a.r + (b.r - a.r) * (abs(b.y - a.y) < 1e-6 ? 0 : (y - a.y) / (b.y - a.y)))
        }
        return widest
    }

    /// A rounded patch lying on the side: (n + 1) x (n + 1) points, +x = forward, +z = their right. `around` = where, in radians from the front.
    /// `wide` = half its width in radians, `tall` = half its height, `corners` 2 = an oval, higher = squarer, `out` = how far off the surface
    static func patch(on outline: Outline, around: Float = 0, y: Float, wide: Float, tall: Float, corners: Float, out: Float, n: Int) -> [SIMD3<Float>] {
        var points: [SIMD3<Float>] = []
        for j in 0...n {
            let v = cos(Float(j) / Float(n) * .pi), half = wide * pow(max(0, 1 - pow(abs(v), corners)), 1 / corners)
            let h = y + v * tall, r = radius(outline, at: h) * out
            for i in 0...n { let a = around + (Float(i) / Float(n) * 2 - 1) * half; points.append([cos(a) * r, h, sin(a) * r]) }
        }
        return points
    }
}

@MainActor final class PersonFigure {
    static let height: Float = 1.65
    let root = Entity()
    /// See-through, so whoever shows it sets its draw order: after the floor colors
    let shadow: ModelEntity
    let float = Entity(), head = Entity(), hands: [ModelEntity]              // also moved by GuideIdles.swift
    let body: ModelEntity
    private let eyes: [ModelEntity], rim: ModelEntity, speaker: ModelEntity?, pole: ModelEntity
    private let color: EquipmentColor
    private var alarmed = false, light = -1
    static let helmetY: Float = 1.37
    private static let glow = EquipmentModels.color(0.55, 0.93, 1)

    /// `stripe` = the color that tells people apart, `poppy` = the robot who works with you: the only one with a speaker
    init(stripe: EquipmentColor, poppy: Bool = false) {
        color = stripe
        var dark = EquipmentModels.material(EquipmentModels.color(0, 0, 0))
        dark.blending = .transparent(opacity: 0.35)
        shadow = ModelEntity(mesh: Self.turned([(r: 0, y: 0), (r: 0.24, y: 0)]), materials: [dark])
        let whitePaint = Self.paint(EquipmentModels.color(1, 1, 1))
        body = ModelEntity(mesh: Self.turned(PebbleShape.cup), materials: [Self.paint(stripe)])
        rim = ModelEntity(mesh: Self.turned(PebbleShape.rim), materials: [EquipmentModels.material(Self.glow)])
        speaker = poppy ? ModelEntity(mesh: Self.speakerDots(), materials: [EquipmentModels.material(Self.pale(stripe))]) : nil
        let white = ModelEntity(mesh: Self.turned(PebbleShape.helmet), materials: [whitePaint])
        let visor = ModelEntity(mesh: Self.visor(), materials: [EquipmentModels.material(EquipmentModels.color(0.05, 0.06, 0.10))])
        eyes = [Float(-1), 1].map { side in
            let e = ModelEntity(mesh: .generateSphere(radius: 0.06), materials: [EquipmentModels.material(Self.glow)])
            let a = side * 0.40, r = PebbleShape.radius(PebbleShape.helmet, at: Self.eyeY) * 1.032                                              // around the helmet, on the visor
            e.position = [cos(a) * r, Self.eyeY, sin(a) * r]
            e.orientation = simd_quatf(angle: -a, axis: [0, 1, 0])
            e.scale = Self.eyeSize
            return e
        }
        // Mittens: the thumb is a child, so it goes along with whatever the hand does
        hands = [Float(-1), 1].map { side in
            let hand = ModelEntity(mesh: Self.egg(0.078, 0.088), materials: [whitePaint]), thumb = ModelEntity(mesh: Self.egg(0.030, 0.044), materials: [whitePaint])
            thumb.position = [0.045, 0.055, -side * 0.045]
            hand.addChild(thumb)
            return hand
        }
        pole = EquipmentModels.box([1, 0.034, 0.034], at: .zero, EquipmentModels.color(0.80, 0.83, 0.88))
        pole.isEnabled = false

        for part in [white, visor] + eyes { head.addChild(part) }
        head.position.y = Self.helmetY
        body.addChild(rim)
        if let speaker { body.addChild(speaker) }
        for part in [body, head] + hands { float.addChild(part) }
        root.addChild(float)
        shadow.position.y = 0.045
        root.addChild(shadow)
    }

    /// Poppy's speaker: darker between words and white on them. nil = not talking
    func lightSpeaker(_ loud: Float?) {
        let step = loud.map { Int((min(max($0, 0), 1) * 8).rounded()) } ?? -1                 // a new surface only when you'd see it
        guard let speaker, step != light else { return }
        light = step
        speaker.model?.materials = [EquipmentModels.material(step < 0 ? Self.pale(color) : Self.pale(color, by: 0.25 + 0.75 * CGFloat(step) / 8))]
        speaker.scale = step < 0 ? .one : [1 + 0.004 * Float(step), 1, 1 + 0.004 * Float(step)]
    }

    /// The pole is in room coordinates, so it goes next to the figure and not inside it
    var poleEntity: Entity { pole }

    /// `at` = spot on the floor (scan frame), `heading` = the way they face, `walked` = meters so far, `speed` = m/s now (0 = standing),
    /// `poleTo` = the far end of the pole while they handle the source, `busy` = the time, for the small movements
    func pose(at p: SIMD3<Float>, heading: SIMD2<Float>, walked: Float, speed: Float, poleTo end: SIMD3<Float>?, busy: Float = 0) {
        root.position = p
        groundShadow(p.y)
        float.scale = .one
        openEyes(1)
        let turn = simd_quatf(angle: atan2(-heading.y, heading.x), axis: [0, 1, 0])
        root.orientation = turn
        // They glide: a light bob with the distance walked, leaning into it
        let moving: Float = speed > 0.05 ? 1 : 0, phase = walked * 2 * .pi / 0.9
        float.position.y = 0.02 + (moving > 0 ? 0.022 * sin(phase) : 0.010 * sin(busy * 1.8))
        float.orientation = simd_quatf(angle: -0.07 * moving, axis: [0, 0, 1]) * simd_quatf(angle: 0.035 * moving * sin(phase / 2), axis: [1, 0, 0])
        guard let end else {
            pole.isEnabled = false
            head.orientation = simd_quatf(angle: 0, axis: [0, 1, 0])
            for (i, side) in [Float(-1), 1].enumerated() {                  // hands at their sides, swinging a little
                hands[i].position = [0.05 + 0.07 * moving * sin(phase / 2 + (i == 0 ? 0 : .pi)), 0.78, side * 0.30]
            }
            return
        }
        // Both hands on the pole, on the side the source is. The helmet looks at the source, as far as a neck turns
        let local = turn.inverse.act(end - p), side: Float = local.z >= 0 ? 1 : -1, behind = local.x < 0
        head.orientation = simd_quatf(angle: -max(-1.1, min(1.1, atan2(local.z, local.x))), axis: [0, 1, 0])
        let grip = p + turn.act([behind ? 0 : 0.40, 0.98, (behind ? 0.41 : 0.12) * side]), d = end - grip, length = max(simd_length(d), 0.01), way = d / length
        let butt = grip - way * 0.22
        for (i, along) in [Float(-0.10), 0.12].enumerated() { hands[i].setPosition(grip + way * along, relativeTo: root.parent) }
        pole.isEnabled = true
        pole.scale = [length + 0.22, 1, 1]; pole.position = (butt + end) / 2
        pole.orientation = simd_quatf(from: [1, 0, 0], to: way)
    }

    /// Standing by for a plan: breathes, blinks, looks at `look` (a point in the room's frame) and glances around now and then.
    /// `facing` = turn the body this way instead. `cheer` 0...1 = one "ready!" (two small hops, hands up), `wave` 0...1 = one wave
    func wait(at p: SIMD3<Float>, look: SIMD3<Float>, facing: SIMD2<Float>? = nil, time: Double, cheer: Float = 0, wave: Float = 0) {
        root.position = p
        groundShadow(p.y)
        pole.isEnabled = false
        let to = look - (p + [0, Self.helmetY, 0]), way = facing ?? SIMD2(to.x, to.z)
        if simd_length(way) > 0.01 {                                        // turns around smoothly, never snaps
            root.orientation = simd_slerp(root.orientation, simd_quatf(angle: atan2(-way.y, way.x), axis: [0, 1, 0]), 0.12)
        }
        let local = root.orientation.inverse.act(to), t = Float(time.truncatingRemainder(dividingBy: 1000))
        let glance = t.truncatingRemainder(dividingBy: 8), aside = glance > 6 && cheer == 0 && wave == 0 ? 0.55 * sin((glance - 6) * .pi) : 0
        let turn = facing == nil ? -max(-1.1, min(1.1, atan2(local.z, local.x))) + aside : 0
        let up = facing == nil ? max(-0.35, min(0.45, atan2(local.y, simd_length(SIMD2(local.x, local.z))))) : 0
        head.orientation = simd_slerp(head.orientation, simd_quatf(angle: turn, axis: [0, 1, 0]) * simd_quatf(angle: up, axis: [0, 0, 1]), 0.2)
        openEyes(t.truncatingRemainder(dividingBy: 3.7) < 0.13 ? 0.12 : 1)
        let hop = cheer > 0 ? abs(sin(cheer * 2 * .pi)) : 0, hands = cheer > 0 ? min(1, 3 * sin(cheer * .pi)) : 0
        float.position.y = 0.02 + 0.012 * sin(t * 1.8) + 0.17 * hop
        float.orientation = simd_quatf(angle: 0, axis: [0, 1, 0])
        float.scale = [1 - 0.04 * hop, 1 + 0.07 * hop, 1 - 0.04 * hop]
        let raised = wave > 0 ? min(1, 4 * sin(wave * .pi)) : 0
        for (i, side) in [Float(-1), 1].enumerated() {
            let lift = max(hands, i == 1 ? raised : 0), sway = i == 1 ? raised * 0.09 * sin(wave * 6 * .pi) : 0
            self.hands[i].position = [0.05 + 0.08 * lift, 0.78 + 0.012 * sin(t * 1.8 + 0.6) + 0.42 * lift, side * (0.30 + 0.10 * lift) + sway]
        }
    }

    /// On the menu: small, upright on the screen and facing you. `spot` = where, turned so its +x points at you
    /// `extra` = something laid over that (GuideIdles.swift)
    func stand(on spot: Transform, time: Double, cheer: Float, wave: Float, extra: () -> Void = {}) {
        inside(spot) {
            wait(at: .zero, look: [5, Self.helmetY, 0], time: time, cheer: cheer, wave: wave)
            whole()
            extra()
        }
    }

    /// Between the menu and the room. `ahead` = the way they face, in the room's frame
    func fly(through now: Transform, ahead: SIMD3<Float>, time: Double) {
        let way = now.rotation.inverse.act(ahead)
        inside(now) { fly(at: .zero, heading: [way.x, way.z], time: time, lean: 1) }
    }

    /// Poses them as if they stood on a floor, then moves, turns and sizes the whole figure. No shadow: there's no floor
    private func inside(_ frame: Transform, _ pose: () -> Void) {
        root.orientation = frame.rotation.inverse * root.orientation
        pose()
        root.transform = Transform(scale: frame.scale, rotation: simd_normalize(frame.rotation * root.orientation), translation: frame.translation)
        shadow.isEnabled = false
    }

    /// In the air: leans into it, hands trailing. `p.y` = height over the floor; the shadow stays down there
    func fly(at p: SIMD3<Float>, heading: SIMD2<Float>, time: Double, lean: Float? = nil) {
        let fast = lean ?? min(simd_distance(root.position, p) / 0.05, 1)
        moves(to: p, heading: heading, quick: 0.18)
        let t = Float(time.truncatingRemainder(dividingBy: 1000))
        head.orientation = simd_slerp(head.orientation, simd_quatf(angle: 0.12, axis: [0, 0, 1]), 0.2)
        float.orientation = simd_slerp(float.orientation, simd_quatf(angle: -0.30 * fast, axis: [0, 0, 1]), 0.2)
        place(hands: [[-0.10, 0.74, -0.34], [-0.10, 0.74, 0.34]], breath: 0.02 * sin(t * 6))
    }

    enum Sign { case stop, no, here }

    /// Next to something: first they point at it, then they turn to you and say it with their hands:
    /// `.stop` = lean away and hold up a hand, `.no` = shake their head and wag a finger, `.here` = keep pointing
    func point(at p: SIMD3<Float>, to spot: SIMD3<Float>, look: SIMD3<Float>, saying sign: Sign, t: Double, time: Double) {
        let there = simd_normalize(SIMD2(spot.x - p.x, spot.z - p.z) + SIMD2(1e-4, 0)), you = simd_normalize(SIMD2(look.x - p.x, look.z - p.z) + SIMD2(1e-4, 0))
        let cycle = t.truncatingRemainder(dividingBy: 6), pointing = cycle < 2.4
        // While pointing they stand side-on to you, or their own back would hide the hand
        let left = SIMD2(-you.y, you.x), across = simd_dot(left, there) >= 0 ? left : -left
        moves(to: p, heading: pointing ? across + you * 0.7 : you + there * 0.35, quick: 0.12)
        turnHead(to: pointing ? spot : look, shake: sign == .no && !pointing && cycle < 4.8 ? 0.38 * sin(Float(cycle - 2.4) * 7) : 0)
        // The hand on the side of the hot spot keeps pointing at it. The other one talks to you
        let local = root.orientation.inverse.act(spot - p), side: Float = local.z >= 0 ? 1 : -1, shoulder = SIMD3<Float>(0.05, 1.0, side * 0.26)
        let out = shoulder + simd_normalize(local - shoulder) * (0.44 + 0.04 * sin(Float(cycle) * 5))
        let rest = SIMD3<Float>(0.05, 0.78, -side * 0.30), wag: Float = sign == .no ? 0.13 * sin(Float(cycle) * 9) : 0
        let stop = sign == .here ? rest : SIMD3<Float>(0.40, 1.22 + (sign == .stop ? 0.02 * sin(Float(cycle) * 7) : 0), -side * 0.34 + wag)
        let a = side < 0 ? out : pointing ? rest : stop, b = side < 0 ? (pointing ? rest : stop) : out
        place(hands: [a, b], breath: 0)
        let away = pointing ? SIMD3<Float>.zero : root.orientation.inverse.act([-there.x, 0, -there.y])     // which way to lean, seen from them
        let lean = simd_quatf(angle: pointing || sign == .here ? 0 : 0.20, axis: simd_normalize(simd_cross([0, 1, 0], away) + [0, 0, 1e-4]))
        float.orientation = simd_slerp(float.orientation, lean, 0.12)
        blink(time)
    }

    /// Next to something nobody has identified: looks it over with a hand on the chin, then looks at you: "do you know?"
    func wonder(at p: SIMD3<Float>, about spot: SIMD3<Float>, look: SIMD3<Float>, t: Double, time: Double) {
        let there = simd_normalize(SIMD2(spot.x - p.x, spot.z - p.z) + SIMD2(1e-4, 0)), you = simd_normalize(SIMD2(look.x - p.x, look.z - p.z) + SIMD2(1e-4, 0))
        let left = SIMD2(-you.y, you.x), across = simd_dot(left, there) >= 0 ? left : -left, cycle = Float(t.truncatingRemainder(dividingBy: 6)), asks = cycle > 3.2
        moves(to: p, heading: asks ? you : across + you * 0.7, quick: 0.12)
        turnHead(to: asks ? look : spot + [0, 0.25 * sin(cycle * 2.2), 0], tilt: asks ? 0.34 : 0.22 * sin(cycle * 1.9))
        // Hand on the chin while looking. While asking, that hand turns up
        place(hands: [[0.05, 0.78, -0.30], asks ? [0.28, 0.98, 0.42] : [0.34, 1.10, 0.10]], breath: 0.012 * sin(cycle * 2))
        float.orientation = simd_slerp(float.orientation, simd_quatf(angle: asks ? 0 : -0.10, axis: [0, 0, 1]), 0.12)
        blink(time)
    }

    /// Looks around the room, then at you: both hands out, head to the side. "The scan can't tell"
    func shrug(at p: SIMD3<Float>, look: SIMD3<Float>, t: Double, time: Double) {
        moves(to: p, heading: SIMD2(look.x - p.x, look.z - p.z), quick: 0.12)
        let cycle = Float(t.truncatingRemainder(dividingBy: 6)), looking = cycle < 2.6
        let up: Float = looking ? 0 : min(1, 3 * sin(min((cycle - 2.6) / 2.6, 1) * .pi))
        if looking { head.orientation = simd_slerp(head.orientation, simd_quatf(angle: 0.85 * sin(cycle / 2.6 * 2 * .pi), axis: [0, 1, 0]), 0.15) }
        else { turnHead(to: look, tilt: 0.30 * up) }
        place(hands: [Float(-1), 1].map { [0.05 + 0.13 * up, 0.78 + 0.24 * up, $0 * (0.30 + 0.17 * up)] }, breath: 0.012 * sin(Float(time.truncatingRemainder(dividingBy: 1000)) * 1.8))
        float.position.y += 0.04 * up
        float.orientation = simd_slerp(float.orientation, simd_quatf(angle: 0, axis: [0, 1, 0]), 0.2)
        blink(time)
    }

    private func moves(to p: SIMD3<Float>, heading: SIMD2<Float>, quick: Float) {
        root.position = p
        pole.isEnabled = false
        float.scale = .one
        openEyes(1)
        groundShadow(p.y)
        if simd_length(heading) > 0.01 { root.orientation = simd_slerp(root.orientation, simd_quatf(angle: atan2(-heading.y, heading.x), axis: [0, 1, 0]), quick) }
    }

    private func turnHead(to look: SIMD3<Float>, tilt: Float = 0, shake: Float = 0) {
        let local = root.orientation.inverse.act(look - (root.position + [0, Self.helmetY, 0]))
        let turn = -max(-1.1, min(1.1, atan2(local.z, local.x))), up = max(-0.45, min(0.45, atan2(local.y, simd_length(SIMD2(local.x, local.z)))))
        let wanted = simd_quatf(angle: turn + shake, axis: [0, 1, 0]) * simd_quatf(angle: up, axis: [0, 0, 1]) * simd_quatf(angle: tilt, axis: [1, 0, 0])
        head.orientation = simd_slerp(head.orientation, wanted, 0.18)
    }

    /// Hands move there, they don't jump
    private func place(hands spots: [SIMD3<Float>], breath: Float) {
        float.position.y = 0.02 + breath
        for (hand, spot) in zip(hands, spots) { hand.position += (spot - hand.position) * 0.2 }
    }

    private func blink(_ time: Double) { openEyes(time.truncatingRemainder(dividingBy: 3.7) < 0.13 ? 0.12 : 1) }

    /// The shadow stays on the floor and fades out as they go up
    private func groundShadow(_ height: Float) {
        root.scale = .one                                                   // on a floor they're always life size
        whole()
        shadow.position.y = 0.045 - height
        shadow.isEnabled = height < 2
        shadow.scale = SIMD3(repeating: max(1 - height / 2, 0.01))
    }

    /// An idle that was cut short may have left a part hidden, bigger or off its place
    private func whole() {
        head.position.y = Self.helmetY
        for h in hands { h.scale = .one }
        for part in [body, head] + hands where !part.isEnabled { part.isEnabled = true }
    }

    func openEyes(_ open: Float) { for e in eyes { e.scale = Self.eyeSize * [1, open, 1] } }

    /// Over the limit: the body, the rim and the eyes turn red
    func alarm(_ on: Bool) {
        guard on != alarmed else { return }
        alarmed = on
        let red = EquipmentModels.color(0.93, 0.13, 0.12)
        body.model?.materials = [Self.paint(on ? red : color)]
        speaker?.model?.materials = [EquipmentModels.material(Self.pale(on ? red : color))]
        for e in eyes + [rim] { e.model?.materials = [EquipmentModels.material(on ? EquipmentModels.color(1, 0.35, 0.3) : Self.glow)] }
    }

    private static let eyeY: Float = -0.03, eyeSize = SIMD3<Float>(0.20, 1.2, 0.88)

    // MARK: Shapes and paint (lit materials crashed on the big scan, see RoomModelBuilder, so the round shading is painted on)

    /// Turns an outline (radius, height; top to bottom) around the y axis, like clay on a wheel
    private static func turned(_ outline: [(r: Float, y: Float)]) -> MeshResource {
        let sides = 32
        let top = outline.map(\.y).max() ?? 0, tall = max(top - (outline.map(\.y).min() ?? 0), 1e-6)       // painted by height
        var points: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = []
        for p in outline {
            for s in 0...sides {
                let a = Float(s) / Float(sides) * 2 * .pi                    // starts at the back, so the front is the middle of the picture
                points.append([-cos(a) * p.r, p.y, sin(a) * p.r])
                uv.append([Float(s) / Float(sides), 1 - (top - p.y) / tall])
            }
        }
        return mesh(points, uv, across: sides, down: outline.count - 1)
    }

    private static func egg(_ r: Float, _ h: Float) -> MeshResource { turned((0...16).map { let a = Float($0) / 16 * .pi; return (r: r * sin(a), y: h * cos(a)) }) }

    /// A rounded patch on the front of the helmet
    private static func visor() -> MeshResource {
        let n = 24, points = PebbleShape.patch(on: PebbleShape.helmet, y: eyeY, wide: 1.12, tall: 0.126, corners: 3.6, out: 1.025, n: n)
        return mesh(points, points.map { _ in [0, 0] }, across: n, down: n)
    }

    /// Poppy's speaker: 12 dots in rows of 5, 4 and 3, narrowing with the body
    private static func speakerDots() -> MeshResource {
        let n = 10, r: Float = 0.0225
        var dots: [[SIMD3<Float>]] = []
        for (count, y) in [(5, Float(0.765)), (4, 0.692), (3, 0.622)] {
            let wide = PebbleShape.radius(PebbleShape.cup, at: y)
            for i in 0..<count { dots.append(PebbleShape.patch(on: PebbleShape.cup, around: (Float(i) - Float(count - 1) / 2) * 0.080 / wide, y: y, wide: r / wide, tall: r, corners: 2, out: 1.015, n: n)) }
        }
        return mesh(dots.flatMap { $0 }, dots.flatMap { $0.map { _ in [0, 0] } }, across: n, down: n, pieces: dots.count)
    }

    /// The color of the speaker: theirs, mixed with white
    private static func pale(_ c: EquipmentColor, by k: CGFloat = 0.62) -> EquipmentColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return EquipmentModels.color(r + (1 - r) * k, g + (1 - g) * k, b + (1 - b) * k)
    }

    /// Both sides of every triangle, so it shows whichever way it is wound. `pieces` = grids of the same size, one after the other
    private static func mesh(_ points: [SIMD3<Float>], _ uv: [SIMD2<Float>], across: Int, down: Int, pieces: Int = 1) -> MeshResource {
        var corners: [UInt32] = []
        for j in 0..<(down + 1) * pieces where j % (down + 1) < down {
            for i in 0..<across {
                let a = UInt32(j * (across + 1) + i), b = a + 1, c = a + UInt32(across + 1), d = c + 1
                corners += [a, c, b, b, c, d, a, b, c, b, d, c]
            }
        }
        var d = MeshDescriptor(name: "crew")
        d.positions = MeshBuffers.Positions(points)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        d.primitives = .triangles(corners)
        return (try? MeshResource.generate(from: [d])) ?? .generateSphere(radius: 0.2)
    }

    /// Lighter at the top, darker toward the bottom and the back
    private static func paint(_ color: EquipmentColor) -> UnlitMaterial {
        var m = UnlitMaterial()
        if #available(iOS 18.0, macOS 15.0, *) { m = UnlitMaterial(applyPostProcessToneMap: false) }     // otherwise white comes out a bit gray
        m.color = .init(tint: color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        let n = 64
        var px = [UInt8](repeating: 255, count: n * n * 4)
        for y in 0..<n {
            for x in 0..<n {
                let down = Double(y) / Double(n), front = (1 - cos(Double(x) / Double(n) * 2 * .pi)) / 2
                let dark = 0.42 * pow(down, 1.3) + 0.12 * (1 - front), shine = max(0, 0.3 - down) * 0.9
                for (k, c) in [r, g, b].enumerated() { let v = Double(c) * (1 - dark); px[(y * n + x) * 4 + k] = UInt8(max(0, min(1, v + (1 - v) * shine)) * 255) }
            }
        }
        guard let data = CGDataProvider(data: Data(px) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
              let texture = try? TextureResource.generate(from: image, options: .init(semantic: .color)) else { return m }
        m.color = .init(tint: EquipmentModels.color(1, 1, 1), texture: .init(texture))
        return m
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
