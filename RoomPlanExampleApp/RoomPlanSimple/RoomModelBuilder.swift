/*
Scan-to-Plan addition (not part of the original sample).

Turns a CapturedRoom (walls, doors, windows, objects, floor) into RealityKit boxes, all as children
of ONE entity. Every later layer (tags, heat map, route) will be a child of the same entity, so
they all share one coordinate system and cannot drift apart.

Units are meters, y is up. The returned entity is re-centered so that the middle of the floor is at
(0, 0, 0) and the floor sits at y = 0. That makes it easy to put on a table.
*/

import RealityKit
import RoomPlan
import UIKit
import simd

enum RoomModelBuilder {

    private enum Kind {
        case wall, floor, door, opening, window, object
    }

    /// One draw-order group shared by the room boxes and the heat map tiles
    @available(iOS 18.0, *)
    static let sortGroup = ModelSortGroup()

    /// Fixed draw order for translucent surfaces. ModelSortGroup only exists on iOS 18+; on iOS 17 the app
    /// still works, but wall colors can shift slightly as you walk around (RealityKit sorts by distance).
    static func setDrawOrder(_ entity: ModelEntity, _ order: Int32) {
        if #available(iOS 18.0, *) {
            entity.components.set(ModelSortGroupComponent(group: sortGroup, order: order))
        }
    }

    /// Height of the floor in the scan frame (the same value build() uses to put the floor at y = 0)
    static func floorY(of room: CapturedRoom) -> Float {
        if let floor = room.floors.first { return floor.transform.columns.3.y }
        return room.walls.map { $0.transform.columns.3.y - $0.dimensions.y / 2 }.min() ?? 0
    }

    static func build(from room: CapturedRoom) -> Entity {
        let content = Entity()
        content.name = "RoomContent"

        // Transparent surfaces are normally sorted by distance to the camera, and that guess flips as you
        // walk around, so walls changed color. One sort group with a fixed order makes the draw order the
        // same from every angle: floor first, then walls, then doors/windows, then objects.
        var drawOrder: Int32 = 0
        func add(_ box: ModelEntity) {
            RoomModelBuilder.setDrawOrder(box, drawOrder)
            drawOrder += 1
            content.addChild(box)
        }

        for floor in room.floors {
            add(makeBox(floor.transform, floor.dimensions, .floor, "floor"))
        }
        drawOrder = 100     // orders 1...99 are left for the heat map tiles, which sit on the floor under everything else
        for wall in room.walls {
            add(makeBox(wall.transform, wall.dimensions, .wall, "wall", thickness: 0.10))
        }
        // Doors, openings and windows sit inside a wall. If their box had the same thickness as the wall,
        // both would share the same surface and the GPU would flicker between them (z-fighting).
        // So each one is a bit thicker than the wall and a different amount from the others, which also
        // keeps two duplicate detections at the same spot from fighting each other.
        for (i, door) in room.doors.enumerated() {
            var kind = Kind.door
            if case .door(let isOpen) = door.category, isOpen { kind = .opening }   // open doorway: shown faint
            add(makeBox(door.transform, door.dimensions, kind, "door", thickness: 0.14 + 0.01 * Float(i % 5)))
        }
        for (i, opening) in room.openings.enumerated() {
            add(makeBox(opening.transform, opening.dimensions, .opening, "opening", thickness: 0.15 + 0.01 * Float(i % 5)))
        }
        for (i, window) in room.windows.enumerated() {
            add(makeBox(window.transform, window.dimensions, .window, "window", thickness: 0.14 + 0.012 * Float(i % 5)))
        }
        for object in room.objects {
            add(makeBox(object.transform, object.dimensions, .object, "\(object.category)"))
        }

        // Re-center: middle of the floor at x = 0, z = 0 and the floor at y = 0
        let floorPosition: SIMD3<Float>
        if let floor = room.floors.first {
            floorPosition = SIMD3<Float>(floor.transform.columns.3.x, floor.transform.columns.3.y, floor.transform.columns.3.z)
        } else {
            let ys = room.walls.map { $0.transform.columns.3.y - $0.dimensions.y / 2 }
            floorPosition = SIMD3<Float>(0, ys.min() ?? 0, 0)
        }
        content.position = -floorPosition

        let holder = Entity()
        holder.name = "RoomRoot"
        holder.addChild(content)
        return holder
    }

    // MARK: - Boxes

    private static func makeBox(_ transform: simd_float4x4, _ dimensions: SIMD3<Float>, _ kind: Kind, _ name: String, thickness: Float = 0.06) -> ModelEntity {
        var size = dimensions
        // Walls, doors and the floor have zero depth in the scan, so give them a little thickness to be visible
        if size.z < 0.04 {
            size.z = (kind == .floor) ? 0.02 : thickness
        }
        let entity = ModelEntity(mesh: .generateBox(size: size), materials: [material(for: kind)])
        entity.name = name
        entity.transform = Transform(matrix: transform)
        return entity
    }

    private static func material(for kind: Kind) -> RealityKit.Material {
        switch kind {
        case .wall:    return translucent(UIColor.white, 0.35)
        case .floor:   return translucent(UIColor(white: 0.8, alpha: 1), 0.7)
        case .door:    return translucent(UIColor(red: 0.16, green: 0.62, blue: 0.56, alpha: 1), 0.8)
        case .opening: return translucent(UIColor(red: 0.16, green: 0.62, blue: 0.56, alpha: 1), 0.18)
        case .window:  return translucent(UIColor(red: 0.29, green: 0.44, blue: 0.65, alpha: 1), 0.5)
        // Unlit (flat color) on purpose: lit materials trigger RealityKit's mesh-shadow shader, which crashed on the big scan
        case .object:  return UnlitMaterial(color: UIColor(red: 0.54, green: 0.61, blue: 0.72, alpha: 1))       // blue-gray, like the room pictures: green to red only ever mean radiation
        }
    }

    private static func translucent(_ color: UIColor, _ opacity: Float) -> UnlitMaterial {
        var material = UnlitMaterial(color: color)
        material.blending = .transparent(opacity: .init(floatLiteral: opacity))
        return material
    }
}

// MARK: - Solid style (Walkthrough experiment)
/*
The same room.json, but built to feel like standing in a real room instead of looking at a plan:
  - everything is OPAQUE (no see-through walls), doorways and openings are real holes you can see through
  - windows are glass (the only translucent thing), a ceiling closes the room
  - faces are shaded by which way they point (a fake sun, because lit materials crashed the GPU on the big scan),
    so corners and boxes read as 3D
  - a tiled floor, so you can feel yourself moving
Unlike build(from:), this is NOT re-centered: it stays in the scan frame, so the camera's x/z and the
readout are exactly the scan/route/tag coordinates.
*/
extension RoomModelBuilder {

    static func buildSolid(from room: CapturedRoom) -> Entity {
        let content = Entity()
        content.name = "RoomContent"
        let floorY = RoomModelBuilder.floorY(of: room)

        for floor in room.floors { content.addChild(solidFloor(floor.transform, floor.dimensions)) }

        var wallTop = floorY + 2.4
        var minX = Float.greatestFiniteMagnitude, maxX = -Float.greatestFiniteMagnitude
        var minZ = Float.greatestFiniteMagnitude, maxZ = -Float.greatestFiniteMagnitude
        for wall in room.walls {
            wallTop = max(wallTop, wall.transform.columns.3.y + wall.dimensions.y / 2)
            let c = wall.transform.columns.3, ax = wall.transform.columns.0, h = wall.dimensions.x / 2
            for s: Float in [-1, 1] {
                let x = c.x + ax.x * h * s, z = c.z + ax.z * h * s
                minX = min(minX, x); maxX = max(maxX, x); minZ = min(minZ, z); maxZ = max(maxZ, z)
            }
            solidWall(wall, room: room, into: content)
        }
        for object in room.objects { content.addChild(solidObject(object)) }

        // Ceiling over the walls' bounding rectangle
        if minX < maxX {
            let ceiling = ModelEntity(mesh: .generateBox(size: SIMD3(maxX - minX + 0.2, 0.05, maxZ - minZ + 0.2)),
                                      materials: [UnlitMaterial(color: UIColor(white: 0.93, alpha: 1))])
            ceiling.position = SIMD3((minX + maxX) / 2, wallTop + 0.025, (minZ + maxZ) / 2)
            ceiling.name = "ceiling"
            content.addChild(ceiling)
        }

        let holder = Entity()
        holder.name = "RoomRoot"
        holder.addChild(content)
        return holder
    }

    /// Fake sun: faces turned toward (0.6, 0.8) in x/z are brightest. Returns a 0.62...1.0 multiplier.
    private static func shade(normalX x: Float, normalZ z: Float) -> CGFloat {
        let l = simd_normalize(SIMD2<Float>(0.6, 0.8))
        let d = x * l.x + z * l.y
        return CGFloat(0.62 + 0.38 * (d * 0.5 + 0.5))
    }

    private static func tint(_ c: UIColor, _ k: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(red: r * k, green: g * k, blue: b * k, alpha: 1)
    }

    // MARK: Floor: a plane with a tile texture (a flat color gives no sense of motion)

    private static func solidFloor(_ t: simd_float4x4, _ d: SIMD3<Float>) -> Entity {
        var m = UnlitMaterial(color: UIColor(red: 0.62, green: 0.52, blue: 0.42, alpha: 1))
        if let tex = floorTexture(widthMeters: d.x, heightMeters: d.y) { m.color = .init(tint: .white, texture: .init(tex)) }
        let mesh = MeshResource.generatePlane(width: d.x, height: d.y)
        let holder = Entity()
        holder.name = "floor"
        holder.transform = Transform(matrix: t)
        // Two planes back to back, so the floor shows whichever way its local z happens to point
        let up = ModelEntity(mesh: mesh, materials: [m])
        let down = ModelEntity(mesh: mesh, materials: [m])
        down.orientation = simd_quatf(angle: .pi, axis: [0, 1, 0])
        holder.addChild(up); holder.addChild(down)
        return holder
    }

    /// 0.5 m two-tone tiles with a thin grout line, 48 px per meter
    private static func floorTexture(widthMeters: Float, heightMeters: Float) -> TextureResource? {
        let ppm: CGFloat = 48
        let size = CGSize(width: min(2048, max(64, CGFloat(widthMeters) * ppm)), height: min(2048, max(64, CGFloat(heightMeters) * ppm)))
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            let tile = ppm / 2
            let cols = Int(size.width / tile) + 1, rows = Int(size.height / tile) + 1
            for r in 0..<rows { for c in 0..<cols {
                let even = (r + c) % 2 == 0
                UIColor(red: even ? 0.66 : 0.60, green: even ? 0.56 : 0.50, blue: even ? 0.45 : 0.40, alpha: 1).setFill()
                ctx.fill(CGRect(x: CGFloat(c) * tile, y: CGFloat(r) * tile, width: tile, height: tile))
            } }
            UIColor(white: 0, alpha: 0.25).setFill()
            for c in 0...cols { ctx.fill(CGRect(x: CGFloat(c) * tile - 0.5, y: 0, width: 1, height: size.height)) }
            for r in 0...rows { ctx.fill(CGRect(x: 0, y: CGFloat(r) * tile - 0.5, width: size.width, height: 1)) }
        }
        guard let cg = img.cgImage else { return nil }
        return try? TextureResource.generate(from: cg, options: .init(semantic: .color))
    }

    // MARK: Walls with real doorway / window holes

    private struct Cut { var x0: Float; var x1: Float; var y0: Float; var y1: Float; var glass: Bool }

    private static func solidWall(_ wall: CapturedRoom.Surface, room: CapturedRoom, into content: Entity) {
        let t = wall.transform
        let w = wall.dimensions.x, h = wall.dimensions.y
        let depth: Float = max(wall.dimensions.z, 0.10)
        let inv = t.inverse

        // Doors, openings and windows that sit in this wall, in the wall's own coordinates
        var cuts: [Cut] = []
        func consider(_ s: CapturedRoom.Surface, glass: Bool) {
            let p = inv * SIMD4<Float>(s.transform.columns.3.x, s.transform.columns.3.y, s.transform.columns.3.z, 1)
            guard abs(p.z) < 0.35, abs(p.x) < w / 2 + 0.2 else { return }
            cuts.append(Cut(x0: max(-w / 2, p.x - s.dimensions.x / 2), x1: min(w / 2, p.x + s.dimensions.x / 2),
                            y0: max(-h / 2, p.y - s.dimensions.y / 2), y1: min(h / 2, p.y + s.dimensions.y / 2), glass: glass))
        }
        room.doors.forEach { consider($0, glass: false) }
        room.openings.forEach { consider($0, glass: false) }
        room.windows.forEach { consider($0, glass: true) }

        let n = SIMD2<Float>(t.columns.2.x, t.columns.2.z)
        let wallColor = tint(UIColor(red: 0.93, green: 0.91, blue: 0.86, alpha: 1), shade(normalX: n.x, normalZ: n.y))
        let glass: UnlitMaterial = { var m = UnlitMaterial(color: UIColor(red: 0.6, green: 0.78, blue: 0.9, alpha: 1)); m.blending = .transparent(opacity: .init(floatLiteral: 0.3)); return m }()

        func piece(_ x0: Float, _ x1: Float, _ y0: Float, _ y1: Float, _ material: RealityKit.Material, _ thick: Float) {
            guard x1 - x0 > 0.005, y1 - y0 > 0.005 else { return }
            let e = ModelEntity(mesh: .generateBox(size: SIMD3(x1 - x0, y1 - y0, thick)), materials: [material])
            var local = matrix_identity_float4x4
            local.columns.3 = SIMD4((x0 + x1) / 2, (y0 + y1) / 2, 0, 1)
            e.transform = Transform(matrix: t * local)
            e.name = "wall"
            content.addChild(e)
        }

        var edges: [Float] = [-w / 2, w / 2]
        for c in cuts { edges += [c.x0, c.x1] }
        edges.sort()
        for i in 0..<(edges.count - 1) {
            let x0 = edges[i], x1 = edges[i + 1], mid = (x0 + x1) / 2
            guard x1 - x0 > 0.005 else { continue }
            if let c = cuts.first(where: { $0.x0 <= mid && mid <= $0.x1 }) {
                piece(x0, x1, -h / 2, c.y0, UnlitMaterial(color: wallColor), depth)
                piece(x0, x1, c.y1, h / 2, UnlitMaterial(color: wallColor), depth)
                if c.glass { piece(x0, x1, c.y0, c.y1, glass, 0.02) }
            } else {
                piece(x0, x1, -h / 2, h / 2, UnlitMaterial(color: wallColor), depth)
            }
        }
    }

    // MARK: Objects: six shaded faces so a box reads as a box

    private static func objectColor(_ c: CapturedRoom.Object.Category) -> UIColor {
        switch c {
        case .storage:                         return UIColor(red: 0.62, green: 0.45, blue: 0.30, alpha: 1)
        case .table:                           return UIColor(red: 0.72, green: 0.56, blue: 0.38, alpha: 1)
        case .sofa, .chair:                    return UIColor(red: 0.42, green: 0.50, blue: 0.62, alpha: 1)
        case .bed:                             return UIColor(red: 0.70, green: 0.62, blue: 0.72, alpha: 1)
        case .television:                      return UIColor(white: 0.15, alpha: 1)
        case .refrigerator, .oven, .dishwasher, .washerDryer, .stove: return UIColor(white: 0.78, alpha: 1)
        default:                               return UIColor(red: 0.80, green: 0.60, blue: 0.40, alpha: 1)
        }
    }

    private static func solidObject(_ o: CapturedRoom.Object) -> Entity {
        let t = o.transform, d = o.dimensions
        let base = objectColor(o.category)
        let holder = Entity()
        holder.name = "\(o.category)"
        holder.transform = Transform(matrix: t)

        func face(_ mesh: MeshResource, at p: SIMD3<Float>, turn: simd_quatf, localNormal n: SIMD3<Float>) {
            let wn = simd_act(Transform(matrix: t).rotation, n)
            let k = n.y > 0.5 ? 1.0 : shade(normalX: wn.x, normalZ: wn.z) * 0.9
            let e = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: tint(base, k))])
            e.position = p
            e.orientation = turn
            holder.addChild(e)
        }
        let id = simd_quatf(angle: 0, axis: [0, 1, 0])
        face(.generatePlane(width: d.x, depth: d.z), at: [0, d.y / 2, 0], turn: id, localNormal: [0, 1, 0])
        let front = MeshResource.generatePlane(width: d.x, height: d.y)
        face(front, at: [0, 0, d.z / 2], turn: id, localNormal: [0, 0, 1])
        face(front, at: [0, 0, -d.z / 2], turn: simd_quatf(angle: .pi, axis: [0, 1, 0]), localNormal: [0, 0, -1])
        let side = MeshResource.generatePlane(width: d.z, height: d.y)
        face(side, at: [d.x / 2, 0, 0], turn: simd_quatf(angle: .pi / 2, axis: [0, 1, 0]), localNormal: [1, 0, 0])
        face(side, at: [-d.x / 2, 0, 0], turn: simd_quatf(angle: -.pi / 2, axis: [0, 1, 0]), localNormal: [-1, 0, 0])
        return holder
    }
}
