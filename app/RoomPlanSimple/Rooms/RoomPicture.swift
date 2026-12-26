/*
Scan-to-Plan addition.

A small 3D picture of a room for the list of rooms: the scanned walls and objects, with what was put on them
(heat map, route, tags, red areas, equipment). Each version has its own files, so each version gets its own picture.

SceneKit draws it without a screen, into an image. (RealityKit would need a live view for that.)
Walls are cut off at 1.2 m so you can look in. Only a picture: nothing is measured from it.
No UIKit in the drawing, so the Mac tool can check it: tools/scan/run_room_picture.sh
*/

import CoreGraphics
import Foundation
import SceneKit
import simd

enum RoomPicture {

    private static let wallHeight: Float = 1.2
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Slow (a moment per room): call it off the main thread. nil if the folder has no readable room.
    static func draw(folder: URL, size: CGSize, withRoute: Bool = true) -> CGImage? {
        guard var f = try? FactInputs.load(from: folder), let bounds = bounds(f), let device = MTLCreateSystemDefaultDevice() else { return nil }
        if !withRoute { f.route = nil }
        let scene = SCNScene()
        let center = (bounds.min + bounds.max) / 2, extent = bounds.max - bounds.min
        let root = SCNNode()
        root.simdPosition = SIMD3(-center.x, -f.floorY, -center.y)              // the middle of the room at 0, the floor at y = 0
        scene.rootNode.addChildNode(root)

        // The floor, with everything that lies on it painted into one image
        if let image = floorImage(f, bounds) {
            let plane = SCNPlane(width: CGFloat(extent.x), height: CGFloat(extent.y))
            plane.firstMaterial = material(image, lit: false)
            let node = SCNNode(geometry: plane)
            node.simdEulerAngles = SIMD3(-.pi / 2, 0, 0)
            node.simdPosition = SIMD3(center.x, f.floorY, center.y)
            root.addChildNode(node)
        }

        let wall = material(color(0.80, 0.84, 0.90)), thing = material(color(0.55, 0.62, 0.72)), machine = material(color(0.98, 0.72, 0.10))
        for w in f.layout.wallSegmentsWithDoorways() {
            let along = w.b - w.a, length = simd_length(along)
            guard length > 0.01 else { continue }
            let height = min(wallHeight, f.layout.wallHeight ?? wallHeight), middle = (w.a + w.b) / 2
            add(SIMD3(length + 0.1, height, 0.1), at: SIMD3(middle.x, f.floorY + height / 2, middle.y), yaw: -atan2(along.y, along.x), wall, to: root)
        }
        for o in f.objects {
            let node = SCNNode(geometry: box(o.size, thing))
            node.simdTransform = o.transform
            root.addChildNode(node)
        }
        for e in EquipmentStore.load(scanFolder: folder) {
            guard let c = e.configuration else { continue }
            let holder = SCNNode()
            holder.simdPosition = SIMD3(e.x, f.floorY, e.z)
            holder.simdEulerAngles = SIMD3(0, e.yaw, 0)
            root.addChildNode(holder)
            add(SIMD3(c.length, c.height, c.width), at: SIMD3((c.minX + c.maxX) / 2, c.height / 2, 0), yaw: 0, machine, to: holder)
        }
        // Pins. Suggested names nobody confirmed are left out, or every object would have one
        let scale = max(extent.x, extent.y) / 10
        for tag in f.tags where !tag.isRejected && !(tag.isPending && !tag.blocksRoute) {
            let ball = SCNSphere(radius: CGFloat(0.16 * max(scale, 0.7)))
            ball.firstMaterial = material(tag.blocksRoute ? color(0.9, 0.1, 0.12) : color(0.1, 0.45, 1), lit: false)
            let node = SCNNode(geometry: ball)
            node.simdPosition = tag.position + SIMD3(0, 0.3, 0)
            root.addChildNode(node)
        }

        light(scene)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera!.usesOrthographicProjection = true
        camera.camera!.zFar = 500
        let direction = simd_normalize(SIMD3<Float>(0.55, 1.05, 0.85))
        camera.simdPosition = direction * 100
        camera.simdLook(at: .zero)
        scene.rootNode.addChildNode(camera)
        frame(f, center, camera, aspect: Float(size.width / size.height))

        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        scene.background.contents = color(0.11, 0.13, 0.17)
        let picture = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
        #if os(macOS)
        return picture.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #else
        return picture.cgImage
        #endif
    }

    // MARK: - Pieces

    /// The part of the floor plan that has something on it, with a little room around it
    private static func bounds(_ f: FactInputs) -> (min: SIMD2<Float>, max: SIMD2<Float>)? {
        let points = f.floorOutlines.flatMap { $0 } + f.layout.walls.flatMap { [$0.a, $0.b] }
        guard var low = points.first else { return nil }
        var high = low
        for p in points { low = simd_min(low, p); high = simd_max(high, p) }
        guard high.x - low.x > 0.1, high.y - low.y > 0.1 else { return nil }
        return (low - 0.1, high + 0.1)
    }

    /// Moves and zooms the camera so the room just fills the picture
    private static func frame(_ f: FactInputs, _ center: SIMD2<Float>, _ camera: SCNNode, aspect: Float) {
        let up = camera.simdWorldUp, right = camera.simdWorldRight
        var low = SIMD2<Float>(repeating: .infinity), high = -low
        for p in f.floorOutlines.flatMap({ $0 }) + f.layout.walls.flatMap({ [$0.a, $0.b] }) {
            for y in [0, wallHeight + 0.4] {
                let q = SIMD3(p.x - center.x, y, p.y - center.y), seen = SIMD2(simd_dot(q, right), simd_dot(q, up))
                low = simd_min(low, seen); high = simd_max(high, seen)
            }
        }
        let middle = (low + high) / 2, half = (high - low) / 2
        camera.simdPosition += right * middle.x + up * middle.y
        camera.camera!.orthographicScale = Double(max(half.y, half.x / aspect) * 1.08)      // half the height it shows
    }

    private static func floorImage(_ f: FactInputs, _ b: (min: SIMD2<Float>, max: SIMD2<Float>)) -> CGImage? {
        let extent = b.max - b.min, perMeter = CGFloat(min(80, 1200 / max(extent.x, extent.y)))
        guard let c = CGContext(data: nil, width: max(1, Int(CGFloat(extent.x) * perMeter)), height: max(1, Int(CGFloat(extent.y) * perMeter)), bitsPerComponent: 8,
                                bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Draw in the scan's own meters. z grows toward the viewer, which is down in the image
        c.translateBy(x: 0, y: CGFloat(c.height))
        c.scaleBy(x: perMeter, y: -perMeter)
        c.translateBy(x: CGFloat(-b.min.x), y: CGFloat(-b.min.y))
        func point(_ p: SIMD2<Float>) -> CGPoint { CGPoint(x: CGFloat(p.x), y: CGFloat(p.y)) }

        c.setFillColor(color(0.93, 0.94, 0.96))
        for outline in f.floorOutlines where outline.count >= 3 {
            c.addLines(between: outline.map(point))
            c.closePath()
            c.fillPath()
        }
        if let h = f.heat, let top = h.inside.indices.filter({ h.inside[$0] }).map({ h.values[$0] }).max(), top > 0 {
            c.setShouldAntialias(false)                                         // or thin lines show between the squares
            for i in h.inside.indices where h.inside[i] && h.uncertainty[i] <= 4 {      // same limits as the heat map in the Workspace
                let rgb = RadiationBands.rgb[RadiationBands.band(forFractionOfPeak: Double(h.values[i] / top))]
                c.setFillColor(color(rgb.x, rgb.y, rgb.z, h.uncertainty[i] <= 2 ? 0.75 : 0.28))
                c.fill(CGRect(x: CGFloat(h.originX + Float(i % h.width) * h.resolution), y: CGFloat(h.originZ + Float(i / h.width) * h.resolution),
                              width: CGFloat(h.resolution), height: CGFloat(h.resolution)))
            }
            c.setShouldAntialias(true)
        }
        for tag in f.tags where tag.blocksRoute && !tag.isRejected {
            let w = CGFloat(tag.blockedWidth), p = point(tag.avoidSpot)
            c.setFillColor(color(0.9, 0.1, 0.12, 0.55))
            c.fill(CGRect(x: p.x - w / 2, y: p.y - w / 2, width: w, height: w))
        }
        let route = RoomFacts.routePoints(f)
        if route.count > 1 {
            c.setLineCap(.round)
            c.setLineJoin(.round)
            for (width, ink) in [(0.34, color(1, 1, 1)), (0.2, color(0.45, 0.2, 0.95))] {
                c.setStrokeColor(ink)
                c.setLineWidth(CGFloat(width * Double(max(extent.x, extent.y) / 10).clamped(0.7, 1.6)))
                c.addLines(between: route.map(point))
                c.strokePath()
            }
        }
        return c.makeImage()
    }

    private static func light(_ scene: SCNScene) {
        for (type, strength, angle) in [(SCNLight.LightType.ambient, 450.0, SIMD3<Float>.zero), (.directional, 750, SIMD3(-1.0, 0.5, 0))] {
            let node = SCNNode()
            node.light = SCNLight()
            node.light!.type = type
            node.light!.intensity = strength
            node.simdEulerAngles = angle
            scene.rootNode.addChildNode(node)
        }
    }

    private static func add(_ size: SIMD3<Float>, at p: SIMD3<Float>, yaw: Float, _ look: SCNMaterial, to parent: SCNNode) {
        let node = SCNNode(geometry: box(size, look))
        node.simdPosition = p
        node.simdEulerAngles = SIMD3(0, yaw, 0)
        parent.addChildNode(node)
    }

    private static func box(_ s: SIMD3<Float>, _ look: SCNMaterial) -> SCNBox {
        let box = SCNBox(width: CGFloat(s.x), height: CGFloat(s.y), length: CGFloat(s.z), chamferRadius: 0)
        box.firstMaterial = look
        return box
    }

    private static func material(_ contents: Any, lit: Bool = true) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = contents
        m.lightingModel = lit ? .lambert : .constant
        return m
    }

    private static func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
        CGColor(colorSpace: space, components: [CGFloat(r), CGFloat(g), CGFloat(b), CGFloat(a)])!
    }
}

private extension Double {
    func clamped(_ low: Double, _ high: Double) -> Double { Swift.min(Swift.max(self, low), high) }
}
