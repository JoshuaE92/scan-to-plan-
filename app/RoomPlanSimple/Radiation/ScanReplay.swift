/*
Scan-to-Plan addition: when a room opens, a little drone flies the way the scan was really made and leaves its line behind.

The way is the scan's own (the survey's reading positions, which follow scan_path.csv). The drone stands for the robot that would carry
the sensor: here a person walked it with a phone. It plays once, about 5 seconds, and any touch on a button ends it.
The line itself stays available under Layers, Walk path.
*/

import RealityKit
import UIKit
import simd

@MainActor final class ScanReplay {
    static let seconds = 5.0, stays = 1.5
    let root = Entity()
    var onEnd: (() -> Void)?
    private let drone = Entity(), points: [SIMD3<Float>], along: [Float]
    private var line: [ModelEntity] = [], rotors: [Entity] = [], since: Double?, facing = simd_quatf(angle: 0, axis: [0, 1, 0])

    init?(_ readings: [SIMD3<Float>]) {
        // Every 15 cm is enough: a hand-held phone wobbles
        var kept: [SIMD3<Float>] = []
        for p in readings { if let last = kept.last, simd_distance(last, p) < 0.15 { continue }; kept.append(p) }
        points = kept
        guard points.count > 4 else { return nil }
        var far: [Float] = [0]
        for (a, b) in zip(kept, kept.dropFirst()) { far.append(far.last! + simd_distance(a, b)) }
        along = far
        root.name = "ScanReplay"
        let mesh = MeshResource.generateBox(size: 1), paint = UnlitMaterial(color: SurveyLayer.trailColor)
        for (a, b) in zip(points, points.dropFirst()) {
            let piece = ModelEntity(mesh: mesh, materials: [paint])
            piece.position = (a + b) / 2; piece.orientation = simd_quatf(from: [0, 0, 1], to: simd_normalize(b - a)); piece.scale = [0.05, 0.05, simd_distance(a, b) + 0.02]
            piece.isEnabled = false
            root.addChild(piece); line.append(piece)
        }
        // The drone: the robots' white shell, a dark eye, four rotors
        let shell = ModelEntity(mesh: .generateSphere(radius: 0.20), materials: [SimpleMaterial(color: .white, roughness: 0.6, isMetallic: false)])
        shell.scale = [1, 0.6, 1.15]
        let eye = ModelEntity(mesh: .generateSphere(radius: 0.10), materials: [UnlitMaterial(color: .black)])
        eye.position = [0, -0.01, 0.17]; eye.scale = [1.2, 0.7, 0.7]
        drone.addChild(shell); drone.addChild(eye)
        for (x, z) in [(1, 1), (-1, 1), (-1, -1), (1, -1)] as [(Float, Float)] {
            let arm = ModelEntity(mesh: .generateBox(size: [0.03, 0.03, 0.34]), materials: [UnlitMaterial(color: UIColor(white: 0.55, alpha: 1))])
            arm.position = [x * 0.17, 0.05, z * 0.17]; arm.orientation = simd_quatf(angle: atan2(x, z), axis: [0, 1, 0])
            let blade = ModelEntity(mesh: .generateBox(size: [0.30, 0.012, 0.045], cornerRadius: 0.006), materials: [UnlitMaterial(color: UIColor(white: 0.2, alpha: 1))])
            blade.position = [x * 0.29, 0.09, z * 0.29]
            drone.addChild(arm); drone.addChild(blade); rotors.append(blade)
        }
        drone.scale = SIMD3(repeating: 1.5)
        root.addChild(drone)
        drone.position = points[0]
    }

    func tick(_ now: Double) {
        if since == nil { since = now }
        let t = now - since!
        guard t < Self.seconds + Self.stays else { end(); return }
        let s = Float(min(t / Self.seconds, 1)), eased = s * s * (3 - 2 * s), far = along.last! * eased
        let i = min(max((along.firstIndex { $0 > far } ?? along.count) - 1, 0), points.count - 2)
        let part = min((far - along[i]) / max(along[i + 1] - along[i], 1e-4), 1)
        for (k, piece) in line.enumerated() where !piece.isEnabled && k < i { piece.isEnabled = true }
        if s >= 1 { line.last?.isEnabled = true }
        drone.position = points[i] + (points[i + 1] - points[i]) * part + [0, 0.02 * sin(Float(t) * 7), 0]
        let ahead = points[min(i + 4, points.count - 1)] - points[max(i - 2, 0)]
        if simd_length(SIMD2(ahead.x, ahead.z)) > 0.05 { facing = simd_slerp(facing, simd_quatf(angle: atan2(ahead.x, ahead.z), axis: [0, 1, 0]), 0.12) }
        drone.orientation = facing
        for (k, r) in rotors.enumerated() { r.orientation = simd_quatf(angle: Float(t.truncatingRemainder(dividingBy: 10)) * 31 * (k % 2 == 0 ? 1 : -1), axis: [0, 1, 0]) }
    }

    func end() {
        guard root.parent != nil else { return }
        root.removeFromParent()
        onEnd?(); onEnd = nil
    }
}
