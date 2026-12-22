/*
Scan-to-Plan addition (not part of the original sample).

Draws the tags as pins in AR: a stem, a ball on top, and the label as small 3D text.
Pins are children of the room's content entity ("TagsLayer"), so they stay on the object when you
move, scale or rotate the model. The tag logic (file, ray math) is Tags.swift.
*/

import RealityKit
import UIKit
import simd

enum TagLayer {
    static let pinColor = UIColor(red: 1.0, green: 0.55, blue: 0.0, alpha: 1)      // orange: not used by the heat map's low bands or the violet route
    static let blockerColor = UIColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1)     // red pin = the route avoids this
    static let pendingColor = UIColor.systemGray                                      // gray pin with a "?" = suggested, nobody confirmed it yet
    static let layerName = "TagsLayer"
    static let labelName = "tagLabel"

    static func make(_ tags: [Tag], floorY: Float) -> Entity {
        let layer = Entity()
        layer.name = layerName
        for tag in tags where !tag.isRejected {
            layer.addChild(pin(for: tag))
            if tag.blocksRoute { layer.addChild(avoidZone(for: tag, floorY: floorY)) }
        }
        return layer
    }

    /// The area the route must stay out of: a flat red square on the floor, tag.blockedWidth wide (the marked area plus clearance)
    private static func avoidZone(for tag: Tag, floorY: Float) -> Entity {
        var material = UnlitMaterial(color: blockerColor)
        material.blending = .transparent(opacity: .init(floatLiteral: 0.35))
        let zone = ModelEntity(mesh: .generateBox(size: SIMD3(tag.blockedWidth, 0.02, tag.blockedWidth)), materials: [material])
        zone.name = "avoid-" + tag.id
        zone.position = SIMD3(tag.position.x, floorY + 0.05, tag.position.z)
        return zone
    }

    private static func pin(for tag: Tag) -> Entity {
        let pin = Entity()
        pin.name = "tag-" + tag.id
        pin.position = tag.position
        let material = UnlitMaterial(color: tag.blocksRoute ? blockerColor : tag.isPending ? pendingColor : pinColor)

        let stem = ModelEntity(mesh: .generateBox(size: SIMD3(0.03, 0.4, 0.03)), materials: [material])
        stem.position = SIMD3(0, 0.2, 0)
        let ball = ModelEntity(mesh: .generateSphere(radius: 0.13), materials: [material])
        ball.position = SIMD3(0, 0.45, 0)
        pin.addChild(stem)
        pin.addChild(ball)

        if !tag.label.isEmpty {
            // "holder" is what turns to face the camera (WorkspaceARViewController.faceLabels); the text and its
            // dark backing plate are children, so they turn together around the label's center.
            let holder = Entity()
            holder.name = labelName
            holder.position = SIMD3(0, 0.68, 0)
            let text = MeshResource.generateText(tag.isPending ? tag.label + "?" : tag.label, extrusionDepth: 0.01, font: .systemFont(ofSize: 0.2, weight: .bold),
                                                 containerFrame: .zero, alignment: .center, lineBreakMode: .byTruncatingTail)
            let bounds = text.bounds
            let label = ModelEntity(mesh: text, materials: [UnlitMaterial(color: .white)])
            label.position = SIMD3(-bounds.center.x, -bounds.center.y, 0.02)
            let plate = ModelEntity(mesh: .generateBox(size: SIMD3(bounds.extents.x + 0.1, bounds.extents.y + 0.08, 0.01)),
                                    materials: [UnlitMaterial(color: UIColor.black.withAlphaComponent(0.75))])
            holder.addChild(plate)
            holder.addChild(label)
            pin.addChild(holder)
        }
        return pin
    }
}
