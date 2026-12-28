/*
Scan-to-Plan addition (not part of the original sample).

Draws the tags as pins in AR: a stem, a ball on top, and the label as small 3D text.
Pins are children of the room's content entity ("TagsLayer"), so they stay on the object when you
move, scale or rotate the model. The tag logic (file, ray math) is Tags.swift.
*/

import RealityKit
import UIKit
import simd

/// Everyone's color. Nothing the heat map (green to red), the furniture (tan) or the route (violet) uses.
enum TeamColor {
    static let all: [UIColor] = [.systemBlue, UIColor(red: 1, green: 0.18, blue: 0.57, alpha: 1), UIColor(red: 0, green: 0.58, blue: 0.66, alpha: 1),
                                 UIColor(white: 0.13, alpha: 1), UIColor(red: 0.72, green: 0, blue: 0.78, alpha: 1), UIColor(red: 0.05, green: 0.14, blue: 0.5, alpha: 1)]

    /// `team`: which color each name has (Team.colors)
    static func of(_ name: String?, _ team: [String: Int]) -> UIColor? {
        name.flatMap { team[$0] }.map { all[(($0 % all.count) + all.count) % all.count] }
    }
}

enum TagLayer {
    static let pinColor = UIColor(red: 1.0, green: 0.55, blue: 0.0, alpha: 1)      // orange: not used by the heat map's low bands or the violet route
    static let blockerColor = UIColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1)     // red stem and area = the route avoids this
    static let pendingColor = UIColor.systemGray                                      // gray pin with a "?" = suggested, nobody confirmed it yet
    static let layerName = "TagsLayer"
    static let labelName = "tagLabel"
    private static let captionName = "tagCaption"            // the small name of a suggestion
    private static let alarmName = "tagAlarm"                // the name of a possible hazard, or the "?" of something nobody could make out

    /// What the ordinary suggestions look like. Possible hazards and open questions always show
    enum Look { case names, dots }

    static func make(_ tags: [Tag], floorY: Float, team: [String: Int] = [:], look: Look = .dots) -> Entity {
        let layer = Entity()
        layer.name = layerName
        var alarms = 0
        for (i, tag) in tags.enumerated() where !tag.isRejected {
            layer.addChild(pin(for: tag, team, look, lift: 0.5 * Float(alarms % 3)))
            if tag.isPending, tag.blocksRoute { alarms += 1 }
            if tag.blocksRoute { layer.addChild(avoidZone(for: tag, floorY: floorY, index: i)) }
        }
        return layer
    }

    /// A suggestion's name keeps about the same size on the screen, so you can read it from far away and it isn't in the way up close.
    /// `away`: how far the camera is, in the room's meters
    private static func resize(_ caption: Entity, away: Float) {
        let isAlarm = caption.name == alarmName
        let size = min(max(away * 0.1, isAlarm ? 0.5 : 0.35), 1.5)
        caption.scale = SIMD3(repeating: size)
        caption.position = SIMD3(0, (isAlarm ? 0.65 : 0.22) + 0.14 * size, 0)      // its lower edge stays just above the dot or ball
    }

    /// Names that just came in grow out of their object, one after the other. `layer` has to be in the scene already
    static func pop(_ ids: [String], in layer: Entity) {
        for (i, id) in ids.enumerated() {
            guard let pin = layer.children.first(where: { $0.name == "tag-" + id }) else { continue }
            let full = pin.transform
            pin.scale = SIMD3(repeating: 0.01)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35 * Double(i)) { [weak pin] in       // gone if the pins were drawn again meanwhile
                pin?.move(to: full, relativeTo: pin?.parent, duration: 0.35, timingFunction: .easeOut)
            }
        }
    }

    /// The names of the ordinary things shrink away, before the pins are drawn again without them
    static func hideNames(in layer: Entity, seconds: Double) {
        for pin in layer.children {
            guard let name = pin.children.first(where: { $0.name == captionName }) else { continue }
            name.name = ""                                     // so `face` leaves its size alone
            var small = name.transform
            small.scale = SIMD3(repeating: 0.01); small.translation = SIMD3(0, 0.12, 0)
            name.move(to: small, relativeTo: pin, duration: seconds, timingFunction: .easeIn)
        }
    }

    /// The area the route must stay out of: a flat red square on the floor, tag.blockedWidth wide (the marked area plus clearance)
    /// See-through things are drawn in a fixed order: floor, heat map, then this. Without that the phone guesses which one is
    /// in front, and its guess flips as you move, so the heat map seemed to bleed into the red. (The fixed order needs iOS 18;
    /// the solid border doesn't, so the area is always clear.) `index`: overlapping areas get slightly different heights.
    private static func avoidZone(for tag: Tag, floorY: Float, index: Int) -> Entity {
        var material = UnlitMaterial(color: blockerColor)
        material.blending = .transparent(opacity: .init(floatLiteral: 0.6))
        let zone = Entity()
        zone.name = "avoid-" + tag.id
        zone.position = SIMD3(tag.avoidSpot.x, floorY + 0.05 + 0.003 * Float(index % 5), tag.avoidSpot.y)
        let w = tag.blockedWidth, edge: Float = 0.05
        let fill = ModelEntity(mesh: .generateBox(size: SIMD3(w, 0.02, w)), materials: [material])
        RoomModelBuilder.setDrawOrder(fill, 90 + Int32(index % 5))        // heat map tiles are 1...10, walls start at 100
        zone.addChild(fill)
        let solid = UnlitMaterial(color: blockerColor)
        for side in [Float(-1), 1] {
            let along = ModelEntity(mesh: .generateBox(size: SIMD3(w, 0.03, edge)), materials: [solid])
            along.position = SIMD3(0, 0.005, side * (w - edge) / 2)
            let across = ModelEntity(mesh: .generateBox(size: SIMD3(edge, 0.03, w)), materials: [solid])
            across.position = SIMD3(side * (w - edge) / 2, 0.005, 0)
            zone.addChild(along)
            zone.addChild(across)
        }
        return zone
    }

    private static func pin(for tag: Tag, _ team: [String: Int], _ look: Look, lift: Float) -> Entity {
        let pin = Entity()
        pin.name = "tag-" + tag.id
        pin.position = tag.position
        // The ball has the color of whoever made it. The stem says what it means: red = the route avoids this.
        let meaning = tag.blocksRoute ? blockerColor : tag.isPending ? pendingColor : pinColor
        let person = TeamColor.of(tag.owner, team)
        // Nobody could make out what it is: a white "?". Not red (that means: the route avoids it) and no color of the heat map
        if tag.isOpenQuestion {
            let stem = ModelEntity(mesh: .generateBox(size: SIMD3(0.03, 0.5, 0.03)), materials: [UnlitMaterial(color: .white)])
            stem.position = SIMD3(0, 0.25, 0)
            let mark = sign(" ? ", "", .white, ink: .black)
            mark.name = alarmName
            resize(mark, away: 6)
            pin.addChild(stem); pin.addChild(mark)
            return pin
        }
        // Suggested, ordinary, not confirmed: a small dot, with a small name and a "?" while names are shown
        if tag.isPending, !tag.blocksRoute {
            let dot = ModelEntity(mesh: .generateSphere(radius: 0.08), materials: [UnlitMaterial(color: pendingColor)])
            dot.position = SIMD3(0, 0.12, 0)
            pin.addChild(dot)
            if look == .names, !tag.label.isEmpty, tag.label != StandInLabeler.unknown, !AutoLabel.isTestLabel(tag) {
                let name = sign(tag.label + "?", "", UIColor(white: 0.3, alpha: 1))
                name.name = captionName                       // `face` gives it its size
                resize(name, away: 6)
                pin.addChild(name)
            }
            return pin
        }
        let material = UnlitMaterial(color: person ?? meaning)

        // Signs of possible hazards stand at three heights (`lift`), so neighbors don't cover each other
        let lift = tag.isPending ? lift : 0, top = Entity()
        top.position = SIMD3(0, lift, 0)
        let stem = ModelEntity(mesh: .generateBox(size: SIMD3(0.03, 0.4 + lift, 0.03)), materials: [UnlitMaterial(color: tag.blocksRoute ? blockerColor : person ?? meaning)])
        stem.position = SIMD3(0, (0.4 + lift) / 2, 0)
        let ball = ModelEntity(mesh: .generateSphere(radius: 0.13), materials: [material])
        ball.position = SIMD3(0, 0.45 + lift, 0)
        pin.addChild(stem)
        pin.addChild(ball)

        if !tag.label.isEmpty {
            let notes = tag.isPending ? 0 : tag.shownNotes.count
            let small = [tag.owner, notes == 0 ? nil : notes == 1 ? "1 note" : "\(notes) notes"].compactMap { $0 }.joined(separator: " · ")
            let sign = sign(tag.isPending ? tag.label + "?" : tag.label, small, tag.isPending ? blockerColor : person ?? UIColor.black.withAlphaComponent(0.75))
            sign.position = SIMD3(0, 0.72, 0)
            if tag.isPending {
                sign.name = alarmName
                resize(sign, away: 6)
                top.addChild(sign)
                pin.addChild(top)
            } else { pin.addChild(sign) }
        }
        return pin
    }

    /// The pins at this point of the screen (rules: PinOnScreen). `maxDepth`: leave out pins behind a wall.
    static func tapped(_ point: CGPoint, in arView: ARView, room: Entity, tags: [Tag], maxDepth: Float = .infinity) -> [Tag] {
        guard let layer = room.findEntity(named: layerName), layer.isEnabled else { return [] }
        let camera = arView.cameraTransform
        let ahead = camera.rotation.act(SIMD3(0, 0, -1))
        let shown = tags.filter { !$0.isRejected }
        let pins = shown.compactMap { tag -> PinOnScreen? in
            guard let pin = layer.children.first(where: { $0.name == "tag-" + tag.id }) else { return nil }
            let depth = simd_length(pin.convert(position: SIMD3(0, 0.45, 0), to: nil) - camera.translation)
            guard depth <= maxDepth else { return nil }
            let parts = pin.children.compactMap { part -> CGRect? in
                let b = part.visualBounds(relativeTo: part)
                var spots: [CGPoint] = []
                for x in [b.min.x, b.max.x] { for y in [b.min.y, b.max.y] { for z in [b.min.z, b.max.z] {
                    let world = part.convert(position: SIMD3(x, y, z), to: nil)
                    guard simd_dot(world - camera.translation, ahead) > 0.01, let p = arView.project(world) else { return nil }     // behind you
                    spots.append(p)
                } } }
                let xs = spots.map(\.x), ys = spots.map(\.y)
                return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            }
            return PinOnScreen(id: tag.id, parts: parts, isPending: tag.isPending, depth: depth)
        }
        return PinOnScreen.tapped(point, pins).compactMap { id in shown.first { $0.id == id } }
    }

    /// Opens the pin you tapped, or asks which one if they overlap there
    static func choose(_ found: [Tag], at point: CGPoint, on screen: UIViewController, open: @escaping (Tag) -> Void) {
        guard found.count > 1 else { found.first.map(open); return }
        let sheet = UIAlertController(title: "Which one?", message: nil, preferredStyle: .actionSheet)
        for tag in found.prefix(6) {
            let name = (tag.label.isEmpty ? "Tag" : tag.label) + (tag.isPending ? "?" : "") + (tag.owner.map { " · \($0)" } ?? "")
            sheet.addAction(UIAlertAction(title: name, style: .default) { _ in open(tag) })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = screen.view           // iPad and Mac need a place to point at
        sheet.popoverPresentationController?.sourceRect = CGRect(origin: point, size: .zero)
        screen.present(sheet, animated: true)
    }

    /// Text on a plate, with a smaller second line. Turns to face you: see `face`.
    static func sign(_ title: String, _ small: String, _ color: UIColor, ink: UIColor = .white) -> Entity {
        let holder = Entity()
        holder.name = labelName
        var lines: [(ModelEntity, SIMD3<Float>)] = []
        for (text, size) in [(title, CGFloat(0.2)), (small, 0.12)] where !text.isEmpty {
            let mesh = MeshResource.generateText(text, extrusionDepth: 0.01, font: .systemFont(ofSize: size, weight: .bold),
                                                 containerFrame: .zero, alignment: .center, lineBreakMode: .byTruncatingTail)
            let line = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: ink)])
            line.position = SIMD3(-mesh.bounds.center.x, -mesh.bounds.center.y, 0.02)
            lines.append((line, mesh.bounds.extents))
        }
        let gap: Float = 0.05
        let width = lines.map(\.1.x).max() ?? 0, height = lines.map(\.1.y).reduce(0, +) + gap * Float(max(lines.count - 1, 0))
        var top = height / 2
        for (line, size) in lines {
            line.position.y += top - size.y / 2
            top -= size.y + gap
            holder.addChild(line)
        }
        holder.addChild(ModelEntity(mesh: .generateBox(size: SIMD3(width + 0.1, height + 0.1, 0.01)), materials: [UnlitMaterial(color: color)]))
        return holder
    }

    /// Every frame: turns the signs on tags and machines to the camera, around the vertical axis only (so they stay upright).
    /// (RealityKit has a BillboardComponent, but only on iOS 18+; this works on 17 too.) `camera`: in world coordinates.
    static func face(in room: Entity, camera: SIMD3<Float>) {
        for name in [layerName, EquipmentLayer.layerName] {
            guard let layer = room.findEntity(named: name), layer.isEnabled else { continue }
            let eye = layer.convert(position: camera, from: nil)
            for thing in layer.children {
                guard let sign = (Array(thing.children) + thing.children.flatMap(\.children)).first(where: { [labelName, captionName, alarmName].contains($0.name) }) else { continue }
                if sign.name != labelName { resize(sign, away: simd_distance(eye, thing.position)) }
                let to = camera - sign.position(relativeTo: nil)
                guard simd_length(SIMD2(to.x, to.z)) > 1e-5 else { continue }
                sign.setOrientation(simd_quatf(angle: atan2(to.x, to.z), axis: SIMD3(0, 1, 0)), relativeTo: nil)
            }
        }
    }
}
