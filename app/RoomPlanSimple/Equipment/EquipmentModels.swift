/*
Scan-to-Plan addition: the 3D models of the catalog equipment, built from simple shapes in code, and the
EquipmentLayer that puts placed equipment into a room. ONE builder used by Workspace, life-size AR and Walkthrough.

Every model is in meters, origin = center of its base on the floor, +x = front, +z = width, +y = up, and its overall
size matches its EquipmentConfiguration (checked by tools/tests/run_equipment_model_selftest.sh). Sizes and sources: Equipment.swift
and docs/equipment/. Part shapes marked "est." in comments are estimates (see each spec's `estimated` list).

Unlit materials on purpose (lit materials crashed RealityKit's shadow shader on the big scan); faces get a fake light by
color, like the rest of the app. Cylinders are our own mesh: MeshResource.generateCylinder needs iOS 18 (phone is 17.1).
*/

import RealityKit
import simd
#if canImport(UIKit)
import UIKit
typealias EquipmentColor = UIColor
#else
import AppKit
typealias EquipmentColor = NSColor
#endif

enum EquipmentModels {

    /// The model for one spec + configuration. Unknown specs get a labeled envelope box (never a wrong-sized model).
    static func make(_ spec: EquipmentSpec, _ c: EquipmentConfiguration) -> Entity {
        let e: Entity
        switch spec.id {
        case "genie-gs1932": e = genie(c)
        case "brokk-200plus": e = brokk(c)
        default: e = envelope(c)
        }
        e.name = "model"
        return e
    }

    // MARK: - Parts

    static func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> EquipmentColor { EquipmentColor(red: r, green: g, blue: b, alpha: 1) }

    static func material(_ c: EquipmentColor) -> UnlitMaterial { UnlitMaterial(color: c) }

    /// A box centered at `at`
    static func box(_ size: SIMD3<Float>, at: SIMD3<Float>, _ c: EquipmentColor) -> ModelEntity {
        let e = ModelEntity(mesh: .generateBox(size: size), materials: [material(c)])
        e.position = at
        return e
    }

    /// A bar from a to b. `thick` = (size across in the plane, size along z) after turning x onto the bar.
    static func bar(_ a: SIMD3<Float>, _ b: SIMD3<Float>, thick: SIMD2<Float>, _ c: EquipmentColor) -> ModelEntity {
        let d = b - a, len = simd_length(d)
        let e = ModelEntity(mesh: .generateBox(size: [max(len, 0.001), thick.x, thick.y]), materials: [material(c)])
        e.position = (a + b) / 2
        if len > 1e-5 { e.orientation = simd_quatf(from: [1, 0, 0], to: d / len) }
        return e
    }

    /// A cylinder lying along z (wheels, track ends), centered at `at`
    static func cylinderZ(radius: Float, length: Float, at: SIMD3<Float>, _ c: EquipmentColor) -> ModelEntity {
        let e = ModelEntity(mesh: cylinderMesh(radius: radius, length: length), materials: [material(c)])
        e.position = at
        return e
    }

    /// Our own cylinder (axis = z, centered): side + both caps, outward-facing triangles
    static func cylinderMesh(radius r: Float, length: Float, segments n: Int = 20) -> MeshResource {
        var pos: [SIMD3<Float>] = [], nor: [SIMD3<Float>] = [], idx: [UInt32] = []
        let h = length / 2
        for i in 0...n {                                         // side: two rings
            let a = Float(i) / Float(n) * 2 * .pi
            let p = SIMD2(cos(a), sin(a))
            pos += [[p.x * r, p.y * r, -h], [p.x * r, p.y * r, h]]
            nor += [[p.x, p.y, 0], [p.x, p.y, 0]]
        }
        for i in 0..<n {
            let k = UInt32(i * 2)
            idx += [k, k + 2, k + 1, k + 1, k + 2, k + 3]
        }
        for (z, sign) in [(h, Float(1)), (-h, Float(-1))] {     // caps
            let center = UInt32(pos.count)
            pos.append([0, 0, z]); nor.append([0, 0, sign])
            for i in 0...n {
                let a = Float(i) / Float(n) * 2 * .pi
                pos.append([cos(a) * r, sin(a) * r, z]); nor.append([0, 0, sign])
            }
            for i in 0..<UInt32(n) {
                if sign > 0 { idx += [center, center + 1 + i, center + 2 + i] } else { idx += [center, center + 2 + i, center + 1 + i] }
            }
        }
        var d = MeshDescriptor(name: "cylinder")
        d.positions = MeshBuffers.Positions(pos)
        d.normals = MeshBuffers.Normals(nor)
        d.primitives = .triangles(idx)
        return (try? MeshResource.generate(from: [d])) ?? .generateBox(size: [r * 2, r * 2, length])
    }

    static func envelope(_ c: EquipmentConfiguration) -> Entity {
        let root = Entity()
        var m = material(color(0.9, 0.6, 0.2))
        m.blending = .transparent(opacity: .init(floatLiteral: 0.5))
        let e = ModelEntity(mesh: .generateBox(size: [c.length, c.height, c.width]), materials: [m])
        e.position = [(c.minX + c.maxX) / 2, c.height / 2, 0]
        root.addChild(e)
        return root
    }

    // MARK: - Genie GS-1932 (2024 sheet: 1.88 x 0.81 x 2.00 m stowed; deck 0.89 m; rails 1.10 m; wheelbase 1.55 m; tires 31 x 11 cm)

    static func genie(_ c: EquipmentConfiguration) -> Entity {
        let root = Entity()
        let blue = color(0.10, 0.42, 0.78), blueDark = color(0.07, 0.30, 0.58), blueTop = color(0.16, 0.52, 0.88)
        let steel = color(0.62, 0.64, 0.66), steelDark = color(0.45, 0.47, 0.50)
        let tire = color(0.08, 0.08, 0.09), deck = color(0.33, 0.34, 0.36)

        // Wheels: wheelbase 1.55 (verified), tire 0.31 dia x 0.11 wide (verified), outside edge at the 0.81 width
        for x: Float in [-0.775, 0.775] { for z: Float in [-0.35, 0.35] {
            root.addChild(cylinderZ(radius: 0.155, length: 0.11, at: [x, 0.155, z], tire))
            root.addChild(cylinderZ(radius: 0.07, length: 0.10, at: [x, 0.155, z], steelDark))        // hub
        } }
        // Chassis (est. 1.80 long, top 0.55): narrow lower tray between the wheels, full-width upper body
        root.addChild(box([1.80, 0.21, 0.56], at: [0, 0.10 + 0.105, 0], blueDark))      // 0.10 ground clearance (verified)
        root.addChild(box([1.80, 0.23, 0.81], at: [0, 0.32 + 0.115, 0], blue))
        root.addChild(box([1.76, 0.01, 0.77], at: [0, 0.555, 0], blueTop))

        // Platform height: stowed 0.89 (verified), raised = max 5.64 (verified)
        let raised = c.id == "raised"
        let deckTop: Float = raised ? 5.64 : 0.89
        let deckThick: Float = 0.08
        let stackBottom: Float = 0.56, stackTop = deckTop - deckThick

        // Scissor stack: 4 stages (est.), arms 1.50 m (est.); fixed arm length, so the stack gets narrower as it rises
        let stages = 4, arm: Float = 1.50
        let h = (stackTop - stackBottom) / Float(stages)
        let span = sqrt(max(arm * arm - h * h, 0.01))
        for z: Float in [-0.30, 0.30] {
            for k in 0..<stages {
                let y0 = stackBottom + Float(k) * h, y1 = y0 + h
                root.addChild(bar([-span / 2, y0, z], [span / 2, y1, z], thick: [0.06, 0.04], k % 2 == 0 ? steel : steelDark))
                root.addChild(bar([span / 2, y0, z], [-span / 2, y1, z], thick: [0.06, 0.04], k % 2 == 0 ? steelDark : steel))
            }
        }
        for k in 0...stages {                                                         // cross tubes at the joints
            let y = stackBottom + Float(k) * h
            for x: Float in [-span / 2, span / 2] { root.addChild(box([0.04, 0.04, 0.64], at: [x, y, 0], steelDark)) }
        }

        // Platform 1.88 x 0.78 (verified) + slide-out deck 0.91 (verified) when extended
        // Rail and toeboard centerlines sit 2 cm inside the outline so the 4 cm parts end exactly at 1.88 / 2.79 x 0.78
        let frontX: Float = c.id == "extended" ? 0.94 + 0.91 - 0.02 : 0.94 - 0.02
        root.addChild(box([1.88, deckThick, 0.78], at: [0, deckTop - deckThick / 2, 0], deck))
        if c.id == "extended" {
            root.addChild(box([0.91, deckThick * 0.7, 0.74], at: [0.94 + 0.455 - 0.01, deckTop - deckThick * 0.35, 0], deck))
        }
        // Toeboard 0.15 (verified) around the deck edge
        let rearX: Float = -0.92, halfW: Float = 0.37
        for z in [-halfW, halfW] { root.addChild(box([frontX - rearX + 0.04, 0.15, 0.02], at: [(rearX + frontX) / 2, deckTop + 0.075, z], blue)) }
        for x in [rearX, frontX] { root.addChild(box([0.02, 0.15, 0.74], at: [x, deckTop + 0.075, 0], blue)) }
        // Guardrails 1.10 (verified): top rail ends exactly at deck + 1.10, mid rail halfway; posts every ~0.62 (est.)
        let railTop = deckTop + 1.10 - 0.02, railMid = deckTop + 0.55
        let posts: [Float] = stride(from: rearX, through: frontX + 0.001, by: (frontX - rearX) / Float(c.id == "extended" ? 4 : 3)).map { $0 }
        for z in [-halfW, halfW] {
            for x in posts { root.addChild(box([0.04, 1.10, 0.04], at: [x, deckTop + 0.55, z], blue)) }
            for y in [railTop, railMid] { root.addChild(box([frontX - rearX + 0.04, 0.04, 0.04], at: [(rearX + frontX) / 2, y, z], blue)) }
        }
        for x in [rearX, frontX] {
            for y in [railTop, railMid] { root.addChild(box([0.04, 0.04, 0.74], at: [x, y, 0], blue)) }
        }
        // Controls box on the front rail (shape only)
        root.addChild(box([0.12, 0.20, 0.30], at: [frontX - 0.08, railTop - 0.15, 0], color(0.15, 0.15, 0.16)))
        return root
    }

    // MARK: - Brokk 200+ (200+: 0.78 wide, 1.351 tall, 5.10 m reach; Brokk 200 drawings: 2.963 long, outriggers 2.184 x 2.182)

    static func brokk(_ c: EquipmentConfiguration) -> Entity {
        let root = Entity()
        let body = color(0.20, 0.21, 0.23), bodyTop = color(0.30, 0.31, 0.33), panel = color(0.70, 0.71, 0.72)
        let track = color(0.07, 0.07, 0.08), arm = color(0.26, 0.27, 0.29), armTop = color(0.36, 0.37, 0.39)
        let chrome = color(0.78, 0.79, 0.80), tool = color(0.12, 0.12, 0.13), pad = color(0.15, 0.15, 0.16)
        let working = c.id == "working"

        // Tracks (est. 1.34 long, 0.32 high, 0.18 wide each); outer width 0.78 (200+) or 1.08 extended (200 drawing)
        let trackZ: Float = working ? 0.54 - 0.09 : 0.39 - 0.09
        for z in [-trackZ, trackZ] {
            root.addChild(box([1.02, 0.32, 0.18], at: [0, 0.16, z], track))
            for x: Float in [-0.51, 0.51] { root.addChild(cylinderZ(radius: 0.16, length: 0.18, at: [x, 0.16, z], track)) }
            root.addChild(cylinderZ(radius: 0.10, length: 0.17, at: [-0.51, 0.16, z], color(0.30, 0.30, 0.32)))   // sprocket
        }
        // Undercarriage + turntable (est.)
        root.addChild(box([1.10, 0.15, 0.50], at: [0, 0.395, 0], track))
        // Power unit body (est. 1.46 long, top 1.16), narrower than the 0.78 min width
        root.addChild(box([1.46, 0.69, 0.70], at: [-0.06, 0.47 + 0.345, 0], body))
        root.addChild(box([1.40, 0.02, 0.66], at: [-0.06, 1.17, 0], bodyTop))
        for z: Float in [-0.351, 0.351] { root.addChild(box([0.90, 0.20, 0.01], at: [-0.20, 0.85, z], panel)) }     // side panels

        // Outriggers: feet outer at x = +/-1.09 (2.182 lengthwise, 200 drawing)
        for x: Float in [-0.99, 0.99] { for s: Float in [-1, 1] {
            if working {
                // out to the sides: feet outer at z = +/-1.092 (2.184 wide, 200 drawing)
                let top = SIMD3<Float>(x * 0.62, 0.62, s * 0.30), foot = SIMD3<Float>(x, 0.06, s * 1.032)
                root.addChild(bar(top, foot, thick: [0.10, 0.10], arm))
                root.addChild(box([0.18, 0.04, 0.12], at: [x, 0.02, s * 1.032], pad))
            } else {
                // folded upright at the ends, inside the 0.78 width
                root.addChild(box([0.12, 0.95, 0.10], at: [x, 0.525, s * 0.28], arm))
                root.addChild(box([0.18, 0.04, 0.12], at: [x, 0.02, s * 0.28], pad))
            }
        } }

        // Arm (segment lengths not published: shaped to the drawings). Pivot est. (-0.25, 1.22)
        let pivot = SIMD3<Float>(-0.25, 1.22, 0)
        root.addChild(box([0.30, 0.20, 0.36], at: [-0.30, 1.17, 0], armTop))          // arm base on the turntable
        if working {
            // Level at full reach: breaker tip at x = 5.10 (200+ horizontal reach incl. breaker), arm est. 1.1-1.5 m high
            let e1 = SIMD3<Float>(1.60, 1.50, 0), e2 = SIMD3<Float>(3.60, 1.25, 0), e3 = SIMD3<Float>(4.35, 1.12, 0)
            let tip = SIMD3<Float>(5.10, 1.05, 0)
            root.addChild(bar(pivot, e1, thick: [0.16, 0.22], arm))
            root.addChild(bar(e1, e2, thick: [0.14, 0.18], arm))
            root.addChild(bar(e2, e3, thick: [0.18, 0.20], tool))                     // breaker body (est.)
            root.addChild(bar(e3, tip, thick: [0.06, 0.06], chrome))                  // chisel
            root.addChild(bar([0.0, 1.32, 0], [1.20, 1.52, 0], thick: [0.06, 0.06], chrome))   // hydraulic cylinder
            root.addChild(bar([1.70, 1.56, 0], [3.00, 1.40, 0], thick: [0.05, 0.05], chrome))
        } else {
            // Folded for transport: front at x = 1.87 (2.963 long, 200 drawing), top at 1.34 (< 1.351)
            let e1 = SIMD3<Float>(1.80, 1.26, 0), e2 = SIMD3<Float>(1.62, 0.36, 0)
            root.addChild(bar(pivot, e1, thick: [0.16, 0.22], arm))
            root.addChild(bar(e1, e2, thick: [0.14, 0.18], arm))
            root.addChild(box([0.20, 0.18, 0.24], at: [1.62, 0.30, 0], tool))           // tool coupling (breaker removed)
            root.addChild(bar([0.0, 1.29, 0.12], [1.20, 1.31, 0.12], thick: [0.06, 0.06], chrome))   // hydraulic cylinder
        }
        return root
    }
}

// MARK: - The layer that puts placed equipment into a room (same code for every view)

enum EquipmentLayer {
    static let layerName = "EquipmentLayer"
    static let prefix = "equipment:"
    static let okColor = EquipmentColor(red: 0.20, green: 0.80, blue: 0.40, alpha: 1)
    static let issueColor = EquipmentColor(red: 0.95, green: 0.25, blue: 0.20, alpha: 1)
    static let selectedColor = EquipmentColor(red: 1.00, green: 0.80, blue: 0.10, alpha: 1)

    /// One holder per placement, named "equipment:<id>", at (x, floorY, z) turned by yaw. The holder is a child of the
    /// room's content entity, so it shares the scan frame and scales with the room (1:10 on the table, 1:1 life size).
    static func make(_ items: [EquipmentPlacement], floorY: Float, room: RoomLayout?, selectedId: String? = nil) -> Entity {
        let layer = Entity()
        layer.name = layerName
        for p in items {
            guard let spec = p.spec, let c = p.configuration else { continue }
            let holder = Entity()
            holder.name = prefix + p.id
            holder.position = [p.x, floorY, p.z]
            holder.orientation = simd_quatf(angle: p.yaw, axis: [0, 1, 0])
            holder.addChild(EquipmentModels.make(spec, c))
            // Footprint outline on the floor: green = no geometric conflicts found, red = conflicts (see the info card)
            let issues = room.map { EquipmentFit.issues(for: p, in: $0, others: items) } ?? []
            let outline = p.id == selectedId ? selectedColor : (issues.isEmpty ? okColor : issueColor)
            holder.addChild(footprintOutline(c, outline))
            layer.addChild(holder)
        }
        return layer
    }

    static func footprintOutline(_ c: EquipmentConfiguration, _ color: EquipmentColor) -> Entity {
        let e = Entity()
        e.name = "footprint"
        let y: Float = 0.012, t: Float = 0.03
        let x0 = c.minX, x1 = c.maxX, z = c.width / 2
        for (a, b) in [(SIMD3(x0, y, -z), SIMD3(x1, y, -z)), (SIMD3(x1, y, -z), SIMD3(x1, y, z)),
                       (SIMD3(x1, y, z), SIMD3(x0, y, z)), (SIMD3(x0, y, z), SIMD3(x0, y, -z))] {
            e.addChild(EquipmentModels.bar(a, b, thick: [0.01, t], color))
        }
        // A small arrow at the front so you can tell which way it faces
        e.addChild(EquipmentModels.bar(SIMD3(x1 - 0.25, y, -0.12), SIMD3(x1 - 0.05, y, 0), thick: [0.01, t], color))
        e.addChild(EquipmentModels.bar(SIMD3(x1 - 0.25, y, 0.12), SIMD3(x1 - 0.05, y, 0), thick: [0.01, t], color))
        return e
    }

    /// The placement id of a tapped entity (walks up to its "equipment:<id>" holder)
    static func placementId(of entity: Entity?) -> String? {
        var e = entity
        while let cur = e {
            if cur.name.hasPrefix(prefix) { return String(cur.name.dropFirst(prefix.count)) }
            e = cur.parent
        }
        return nil
    }
}
