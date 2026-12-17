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
        case .object:  return UnlitMaterial(color: UIColor(red: 0.96, green: 0.64, blue: 0.38, alpha: 1))
        }
    }

    private static func translucent(_ color: UIColor, _ opacity: Float) -> UnlitMaterial {
        var material = UnlitMaterial(color: color)
        material.blending = .transparent(opacity: .init(floatLiteral: opacity))
        return material
    }
}
