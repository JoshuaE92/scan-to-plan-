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
    static let layerName = "TagsLayer"

    static func make(_ tags: [Tag]) -> Entity {
        let layer = Entity()
        layer.name = layerName
        for tag in tags { layer.addChild(pin(for: tag)) }
        return layer
    }

    private static func pin(for tag: Tag) -> Entity {
        let pin = Entity()
        pin.name = "tag-" + tag.id
        pin.position = tag.position
        let material = UnlitMaterial(color: pinColor)

        let stem = ModelEntity(mesh: .generateBox(size: SIMD3(0.03, 0.4, 0.03)), materials: [material])
        stem.position = SIMD3(0, 0.2, 0)
        let ball = ModelEntity(mesh: .generateSphere(radius: 0.13), materials: [material])
        ball.position = SIMD3(0, 0.45, 0)
        pin.addChild(stem)
        pin.addChild(ball)

        if !tag.label.isEmpty {
            let text = MeshResource.generateText(tag.label, extrusionDepth: 0.01, font: .systemFont(ofSize: 0.16, weight: .bold),
                                                 containerFrame: .zero, alignment: .center, lineBreakMode: .byTruncatingTail)
            let label = ModelEntity(mesh: text, materials: [UnlitMaterial(color: .white)])
            let width = text.bounds.extents.x
            label.position = SIMD3(-width / 2, 0.65, 0)          // centered above the ball
            pin.addChild(label)
        }
        return pin
    }
}
