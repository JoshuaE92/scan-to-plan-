/*
SurfaceFinder.swift
Shows what the phone sees while it looks for a surface to put the model on, so you know if it's working or if you should aim somewhere else:
  blue grid   = a surface it has confirmed (squares of 10 cm)
  ring        = where you aim. Dashed: nothing there yet. White, lying flat: almost. Green: tap, and the model goes there
All of it goes away once the model is placed.
*/
import ARKit
import RealityKit
import UIKit

@MainActor
final class SurfaceFinder {
    /// A confirmed surface, without ARKit's own type
    struct Patch {
        let id: UUID
        let transform: simd_float4x4
        let points: [SIMD3<Float>]
        let triangles: [UInt32]
    }

    private let root = AnchorEntity(world: matrix_identity_float4x4)
    private let ring = ModelEntity()
    private let searchRing = CAShapeLayer()
    private var grids: [UUID: (entity: ModelEntity, points: [SIMD3<Float>])] = [:]
    private var ringIsReady: Bool?
    private static let ready = UIColor.systemGreen, seen = UIColor.white, grid = UIColor(red: 0.25, green: 0.7, blue: 1, alpha: 1)

    init(in view: ARView) {
        ring.isEnabled = false
        root.addChild(ring)
        view.scene.addAnchor(root)

        let circle = CGRect(x: -34, y: -34, width: 68, height: 68)
        searchRing.path = UIBezierPath(ovalIn: circle).cgPath
        searchRing.fillColor = nil
        searchRing.strokeColor = UIColor.white.withAlphaComponent(0.85).cgColor
        searchRing.lineWidth = 3
        searchRing.lineDashPattern = [10, 8]
        searchRing.isHidden = true
        view.layer.addSublayer(searchRing)
        if !UIAccessibility.isReduceMotionEnabled {
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.byValue = 2 * Double.pi
            turn.duration = 5
            turn.repeatCount = .infinity
            turn.isRemovedOnCompletion = false           // else it stops when the app goes to the background
            searchRing.add(turn, forKey: "turn")
        }
    }

    func remove() {
        root.removeFromParent()
        searchRing.removeFromSuperlayer()
    }

    /// Every frame. `spot` = the surface where you aim, `point` = that place on the screen
    func aim(at point: CGPoint, spot: SIMD3<Float>?, state: SurfaceState, camera: SIMD3<Float>) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        searchRing.position = point
        searchRing.isHidden = spot != nil
        CATransaction.commit()
        ring.isEnabled = spot != nil
        guard let spot else { return }
        if ringIsReady != (state == .ready) {
            ringIsReady = state == .ready
            ring.model = ModelComponent(mesh: Self.ringMesh(filled: state == .ready), materials: [UnlitMaterial(color: state == .ready ? Self.ready : Self.seen)])
        }
        ring.position = spot + SIMD3(0, 0.004, 0)
        ring.scale = SIMD3(repeating: min(max(simd_distance(spot, camera) * 0.09, 0.04), 0.3))
    }

    /// A few times a second: that's as often as the phone learns something new
    func show(_ patches: [Patch]) {
        for (id, old) in grids where !patches.contains(where: { $0.id == id }) {       // it was joined with another one
            old.entity.removeFromParent()
            grids[id] = nil
        }
        for patch in patches {
            let entity = grids[patch.id]?.entity ?? ModelEntity()
            entity.transform = Transform(matrix: patch.transform)
            if grids[patch.id]?.points != patch.points, let mesh = Self.gridMesh(patch) {
                entity.model = ModelComponent(mesh: mesh, materials: [Self.gridMaterial])
                if entity.parent == nil { root.addChild(entity) }
                grids[patch.id] = (entity, patch.points)
            }
        }
    }

    // MARK: - Shapes

    private static func gridMesh(_ patch: Patch) -> MeshResource? {
        guard patch.triangles.count >= 3 else { return nil }
        var d = MeshDescriptor(name: "SurfaceGrid")
        d.positions = MeshBuffers.Positions(patch.points.map { $0 + SIMD3(0, 0.002, 0) })
        d.textureCoordinates = MeshBuffers.TextureCoordinates(patch.points.map { SIMD2($0.x, $0.z) / 0.1 })
        // Both ways around, so it shows from any side (switching that off in the material needs iOS 18)
        d.primitives = .triangles(patch.triangles + patch.triangles.reversed())
        return try? MeshResource.generate(from: [d])
    }

    /// One square of the grid, repeated over the surface
    private static let gridMaterial: UnlitMaterial = {
        let size = CGSize(width: 128, height: 128), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { c in
            grid.withAlphaComponent(0.18).setFill()
            c.fill(CGRect(origin: .zero, size: size))
            grid.withAlphaComponent(0.95).setStroke()
            let edge = UIBezierPath(rect: CGRect(origin: .zero, size: size))
            edge.lineWidth = 8                           // half of it falls outside, the next square draws the other half
            edge.stroke()
        }
        var material = UnlitMaterial(color: grid.withAlphaComponent(0.35))
        if let cg = image.cgImage, let texture = try? TextureResource.generate(from: cg, options: .init(semantic: .color, mipmapsMode: .allocateAndGenerateAll)) {
            let repeating = MTLSamplerDescriptor()
            repeating.sAddressMode = .repeat
            repeating.tAddressMode = .repeat
            repeating.minFilter = .linear
            repeating.magFilter = .linear
            repeating.mipFilter = .linear
            repeating.maxAnisotropy = 8
            material.color = .init(tint: .white, texture: .init(texture, sampler: .init(repeating)))
            material.blending = .transparent(opacity: 1.0)
        }
        return material
    }()

    /// Lies flat, 1 m from the middle to its outer edge. With a dot in it when it's ready
    private static func ringMesh(filled: Bool) -> MeshResource {
        let steps = 48
        var points: [SIMD3<Float>] = [], triangles: [UInt32] = []
        func band(_ inner: Float, _ outer: Float) {
            let first = UInt32(points.count)
            for i in 0...steps {
                let a = Float(i) / Float(steps) * 2 * .pi, way = SIMD3(cos(a), 0, sin(a))
                points += [way * inner, way * outer]
                guard i < steps else { continue }
                let p = first + UInt32(i) * 2
                triangles += [p, p + 2, p + 1, p + 1, p + 2, p + 3]
            }
        }
        band(filled ? 0.8 : 0.88, 1)
        if filled { band(0, 0.18) }
        var d = MeshDescriptor(name: "SurfaceRing")
        d.positions = MeshBuffers.Positions(points)
        d.primitives = .triangles(triangles)
        return (try? MeshResource.generate(from: [d])) ?? .generatePlane(width: 2, depth: 2, cornerRadius: 1)
    }
}

extension SurfaceFinder.Patch {
    init(_ anchor: ARPlaneAnchor) {
        self.init(id: anchor.identifier, transform: anchor.transform, points: anchor.geometry.vertices, triangles: anchor.geometry.triangleIndices.map { UInt32($0) })
    }
}
