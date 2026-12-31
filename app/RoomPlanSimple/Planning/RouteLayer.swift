/*
Scan-to-Plan addition (not part of the original sample).

The suggested route in AR. Nothing is drawn until you pick a start and an end.
The route DRAWS ITSELF as a trail (a marker walks it and leaves the trail behind), PULSES where it crosses the
hottest zone, then continues to the exit. Violet, so it can't be confused with the cyan survey trail.
Always shown with the SIMULATED label (WorkspaceARViewController).
The planning itself (A*, dose) is Router.swift, which is tested on the Mac.
*/

import RealityKit
import RoomPlan
import UIKit
import simd

/// What the card says about a route: three numbers at a glance, a warning if there is one, the rest behind a tap. Or only a message.
struct RouteResult {
    var numbers: [(name: String, value: String)] = []
    var warning: String?
    var details = ""
    var message: String?
    static func says(_ text: String?) -> RouteResult? { text.map { RouteResult(message: $0) } }
}

enum RouteLayer {

    static let routeColor = UIColor(red: 0.55, green: 0.35, blue: 1.0, alpha: 1)      // violet
    static let pulseColor = UIColor.white
    static let hotFraction: Float = 0.5        // "hottest zone" = the red floor. No red floor: cells at or above half of the map's peak

    /// Plans the default mission for this survey and returns the animation (nil if there is no route).
    static func plan(scan: ScanFolder, survey: SurveyData, entry: SIMD2<Float>? = nil, objective: SIMD2<Float>? = nil, tags: [Tag] = [],
                     anchors: [SIMD2<Float>]? = nil, objectiveAnchor: Int = 1, followStraight: Bool = false) -> (RoutePlan, RouteGrid)? {
        guard let room = room(scan: scan, tags: tags), let grid = grid(scan: scan, room: room), let first = survey.readings.first else { return nil }
        if let anchors {                                       // a route the person has dragged: plan through their points
            guard let plan = grid.planThrough(anchors: anchors, objectiveAnchor: objectiveAnchor, followStraight: followStraight) else { return nil }
            return (plan, grid)
        }
        let began = SIMD2(first.position.x, first.position.z)
        guard let plan = grid.planMission(entry: entry ?? grid.doorIn(room, near: began) ?? began, objective: objective) else { return nil }
        return (plan, grid)
    }

    /// Where you can walk in this scan, with the areas marked to avoid blocked off
    static func grid(scan: ScanFolder, tags: [Tag]) -> RouteGrid? {
        room(scan: scan, tags: tags).flatMap { grid(scan: scan, room: $0) }
    }
    private static func room(scan: ScanFolder, tags: [Tag]) -> RoomLayout? {
        (try? RoomLayout.load(from: scan.url.appendingPathComponent("room.json")))?.avoiding(tags).avoiding(EquipmentStore.load(scanFolder: scan.url))
    }
    private static func grid(scan: ScanFolder, room: RoomLayout) -> RouteGrid? {
        (try? SurveyFiles.readJSON(HeatMapGrid.self, from: scan.url.appendingPathComponent("heatmap.json"))).map { RouteGrid(heat: $0, room: room) }
    }

    /// The label under the map: round-trip dose, time and stay limit
    static func summary(_ plan: RoutePlan, settings: RouterSettings) -> RouteResult {
        result(plan.totalDose, plan.walkSeconds / 60, plan.stayLimitMinutes.isFinite ? plan.stayLimitMinutes : nil, limit: settings.doseLimitMicroSv,
               "Going in \(dose(plan.doseIn)) µSv, \(Int(settings.timeAtObjectSeconds)) s of work \(dose(plan.doseAtObjective)) µSv, coming out \(dose(plan.doseOut)) µSv.")
    }

    /// The same label for a finished plan, straight from the saved route
    static func summary(_ saved: RouteFile, title: String = "Agreed route.") -> RouteResult {
        result(saved.totalDose, saved.walkTimeMin, saved.stayLimitMin, limit: saved.doseLimit, title)
    }

    private static func dose(_ v: Double) -> String { v >= 10 ? String(format: "%.0f", v) : (v >= 0.1 ? String(format: "%.2f", v) : String(format: "%.3f", v)) }
    /// Seconds, minutes or hours, rounded down
    private static func time(_ minutes: Double) -> String {
        minutes < 1 ? "\(Int(minutes * 60)) s" : minutes < 10 ? String(format: "%.1f min", (minutes * 10).rounded(.down) / 10) : minutes < 120 ? "\(Int(minutes)) min" : minutes < 6000 ? "\(Int(minutes / 60)) h" : "100+ h"
    }
    private static func result(_ total: Double, _ minutes: Double, _ stay: Double?, limit: Double, _ about: String) -> RouteResult {
        RouteResult(numbers: [("Dose of \(DoseWords.whole(limit))", dose(total) + " µSv"), ("Walk", time(minutes)), ("Stay limit", stay.map(time) ?? "None")],
                    details: about + " \"Stay limit\" is the time at the end of the route before one person reaches \(DoseWords.limit(limit)), an example limit.")
    }

    /// Flat-color material, visible from every side (iOS 17: the meshes have both windings instead)
    static func material(_ color: UIColor) -> UnlitMaterial {
        var m = UnlitMaterial(color: color)
        if #available(iOS 18.0, *) { m.faceCulling = .none }
        return m
    }

    // MARK: - Handles (drag these to reshape the route)

    static let handleColor = UIColor.white
    static let anchorPrefix = "anchor-"      // a point the route visits (draggable)
    static let midPrefix = "mid-"            // between two points: dragging it adds a new point

    /// White balls on the route: big ones at the points it visits (not the entry or the exit), small ones in the
    /// middle of each stretch. Drag a small one to pull the route toward you; it becomes a new point.
    static func makeHandles(plan: RoutePlan, floorY: Float) -> Entity {
        let layer = Entity()
        layer.name = "RouteHandles"
        let y = floorY + 0.12
        func spot(_ i: Int) -> SIMD3<Float> { SIMD3(plan.points[i].x, y, plan.points[i].y) }
        func ball(_ radius: Float, _ opacity: Float, _ name: String, _ at: SIMD3<Float>) {
            var m = UnlitMaterial(color: handleColor)
            m.blending = .transparent(opacity: .init(floatLiteral: opacity))
            let e = ModelEntity(mesh: .generateSphere(radius: radius), materials: [m])
            e.name = name
            e.position = at
            layer.addChild(e)
        }
        for k in 1..<max(plan.anchors.count - 1, 1) { ball(0.15, 0.95, anchorPrefix + "\(k)", spot(plan.anchorPointIndex[k])) }
        for j in 0..<(plan.anchors.count - 1) {
            let mid = (plan.anchorPointIndex[j] + plan.anchorPointIndex[j + 1]) / 2
            if mid != plan.anchorPointIndex[j] && mid != plan.anchorPointIndex[j + 1] { ball(0.1, 0.55, midPrefix + "\(j)", spot(mid)) }
        }
        return layer
    }

    // MARK: - Animation

    final class Animation {
        let root = Entity()
        var onFinish: (() -> Void)?

        private struct Chunk {
            let entity: ModelEntity
            let hot: Bool
            let from: Float            // distance along the route (m) where this piece starts
        }
        private var chunks: [Chunk] = []
        private let marker: ModelEntity
        private let objectiveFlag: ModelEntity
        private let points: [SIMD3<Float>]
        private var cumulative: [Float] = [0]
        private let objectiveDistance: Float
        private let calm = [UnlitMaterial(color: RouteLayer.routeColor)]
        private let bright = [UnlitMaterial(color: RouteLayer.pulseColor)]
        private var timer: Timer?
        private var elapsed: Float = 0
        private var lastBeat = -1
        private let haptic = UIImpactFeedbackGenerator(style: .medium)
        private let speed: Float = 3.0     // model meters per second of animation (not walking speed)

        /// `path`: (x, z) points, entry -> objective -> exit
        init(path: [SIMD2<Float>], objectiveIndex: Int, grid: HeatMapGrid, floorY: Float) {
            root.name = "RouteLayer"
            let y = floorY + 0.08                       // above the heat-map tiles (floor + 0.02)
            points = path.map { SIMD3($0.x, y, $0.y) }
            for k in 1..<max(points.count, 1) { cumulative.append(cumulative[k - 1] + simd_distance(points[k - 1], points[k])) }
            objectiveDistance = cumulative[min(objectiveIndex, points.count - 1)]

            marker = ModelEntity(mesh: .generateSphere(radius: 0.1), materials: [UnlitMaterial(color: RouteLayer.pulseColor)])
            objectiveFlag = ModelEntity(mesh: .generateSphere(radius: 0.16), materials: [UnlitMaterial(color: RouteLayer.routeColor)])
            objectiveFlag.position = points[min(objectiveIndex, points.count - 1)] + SIMD3(0, 0.1, 0)

            // Hot = this cell's heat-map value is within the hottest zone
            let peak = zip(grid.values, grid.inside).filter { $0.1 }.map { $0.0 }.max() ?? 0
            func isHot(_ p: SIMD2<Float>) -> Bool {
                let col = Int((p.x - grid.originX) / grid.resolution), row = Int((p.y - grid.originZ) / grid.resolution)
                guard col >= 0, col < grid.width, row >= 0, row < grid.height else { return false }
                return peak > 0 && grid.values[row * grid.width + col] >= min(RouteLayer.hotFraction * peak, Float(DoseWords.high))
            }

            // Pieces of ~4 segments, so the trail can appear piece by piece
            var i = 0
            while i < points.count - 1 {
                let end = min(i + 4, points.count - 1)
                let piece = Array(points[i...end])
                if let mesh = RouteLayer.tube(piece, radius: 0.04) {
                    let hot = path[i...end].contains(where: isHot)
                    let e = ModelEntity(mesh: mesh, materials: calm)
                    e.isEnabled = false
                    root.addChild(e)
                    chunks.append(Chunk(entity: e, hot: hot, from: cumulative[i]))
                }
                i = end
            }
            marker.isEnabled = false
            objectiveFlag.isEnabled = false
            root.addChild(marker)
            root.addChild(objectiveFlag)
        }

        deinit { timer?.invalidate() }

        func play() {
            stop()
            elapsed = 0
            lastBeat = -1
            for c in chunks { c.entity.isEnabled = false; c.entity.model?.materials = calm }
            objectiveFlag.isEnabled = false
            marker.isEnabled = true
            haptic.prepare()
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick(1.0 / 30) }
        }

        func stop() {
            timer?.invalidate()
            timer = nil
        }

        private func tick(_ dt: Float) {
            elapsed += dt
            let total = cumulative.last ?? 0
            let d = min(elapsed * speed, total)
            marker.position = position(at: d)
            objectiveFlag.isEnabled = d >= objectiveDistance

            var inHotZone = false
            for c in chunks where c.from <= d {
                c.entity.isEnabled = true
                // The piece the marker is on (or just passed) that is hot: that's "bing bing bing"
                if c.hot && d - c.from < 0.9 && d < total { inHotZone = true }
            }

            let beat = Int(elapsed * 3)                       // 3 pulses per second
            let phase = 0.5 + 0.5 * sin(elapsed * 3 * 2 * .pi)
            if inHotZone {
                marker.scale = SIMD3(repeating: 1 + 1.2 * phase)
                for c in chunks where c.hot && c.entity.isEnabled { c.entity.model?.materials = phase > 0.5 ? bright : calm }
                if beat != lastBeat { lastBeat = beat; haptic.impactOccurred() }
            } else {
                marker.scale = SIMD3(repeating: 1)
            }

            if d >= total {
                finish()
            }
        }

        /// Shows the whole route at once (no animation): used while dragging and when restoring
        func showAll() { finish(announce: false) }

        private func finish(announce: Bool = true) {
            stop()
            marker.isEnabled = false
            // The hottest stretch stays highlighted (lighter violet) so it can be seen after the animation
            let light = [UnlitMaterial(color: UIColor(red: 0.85, green: 0.75, blue: 1.0, alpha: 1))]
            for c in chunks { c.entity.isEnabled = true; c.entity.model?.materials = c.hot ? light : calm }
            objectiveFlag.isEnabled = true
            if announce { onFinish?() }
        }

        private func position(at distance: Float) -> SIMD3<Float> {
            guard points.count >= 2 else { return points.first ?? .zero }
            var k = 1
            while k < cumulative.count - 1 && cumulative[k] < distance { k += 1 }
            let span = cumulative[k] - cumulative[k - 1]
            let f = span > 0 ? min(max((distance - cumulative[k - 1]) / span, 0), 1) : 0
            return points[k - 1] + (points[k] - points[k - 1]) * f
        }
    }

    // MARK: - Tube mesh (same idea as the survey trail: a square tube along the points)

    static func tube(_ pts: [SIMD3<Float>], radius: Float) -> MeshResource? {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for i in 0..<(pts.count - 1) {
            let a = pts[i], b = pts[i + 1]
            let d = b - a
            let length = simd_length(d)
            if length < 1e-4 { continue }
            let dir = d / length
            let helper: SIMD3<Float> = abs(dir.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)
            let u = simd_normalize(simd_cross(dir, helper))
            let v = simd_cross(dir, u)
            let corners = [u + v, -u + v, -u - v, u - v]
            let base = UInt32(positions.count)
            for c in corners { positions.append(a + c * radius); normals.append(simd_normalize(c)) }
            for c in corners { positions.append(b + c * radius); normals.append(simd_normalize(c)) }
            for k in 0..<4 {
                let k2 = (k + 1) % 4
                let (a0, a1, b0, b1) = (base + UInt32(k), base + UInt32(k2), base + 4 + UInt32(k), base + 4 + UInt32(k2))
                indices += [a0, a1, b1, a0, b1, b0, a0, b1, a1, a0, b0, b1]
            }
        }
        guard !indices.isEmpty else { return nil }
        var descriptor = MeshDescriptor(name: "RoutePiece")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }
}
