// Mac preview of "Play the plan" and "Can it get here?" in 3D. Same engines, machines and people as the phone app.
// Run: tools/hospital/run_plan_viewer.sh      (--script: one JSON command per line on stdin, used to test it and take pictures)
import AppKit
import SwiftUI
import RealityKit
import simd

typealias V2 = SIMD2<Float>
typealias V3 = SIMD3<Float>
func rgb(_ r: Double, _ g: Double, _ b: Double) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
func p2(_ v: Any?) -> V2 { let a = (v as! [NSNumber]).map(\.floatValue); return V2(a[0], a[1]) }
func lit(_ c: NSColor) -> any RealityKit.Material { SimpleMaterial(color: c, roughness: 0.85, isMetallic: false) }
func dim(_ v: Double) -> String { String(format: "%.0f", v / 10) }        // uSv -> mrem

// MARK: - The hospital

struct Hospital {
    let room: RoomLayout, names: [(String, V2)], objects: [(kind: String, size: V3)]
    let door: V2, source: V2, container: V2, curies: Double
    var rate: Double { 0.29 * curies * 10_000 }                           // uSv/h at 1 m

    init(folder: URL) throws {
        let url = folder.appendingPathComponent("room.json")
        room = try RoomLayout.load(from: url)
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        objects = (json["objects"] as! [[String: Any]]).map { o in
            let d = (o["dimensions"] as! [NSNumber]).map(\.floatValue)
            return ((o["category"] as! [String: Any]).keys.first!, V3(d[0], d[1], d[2]))
        }
        let s = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("scenario.json"))) as! [String: Any]
        names = (s["rooms"] as! [[String: Any]]).map { ($0["name"] as! String, p2($0["at"])) }
        door = p2(s["door"]); source = p2(s["source"]); container = p2(s["container"]); curies = (s["source_activity_Ci"] as! NSNumber).doubleValue
    }

    func grid(speed: Double, limit: Double) -> RouteGrid {
        let w = 180, h = 120, n = w * h
        let heat = HeatMapGrid(originX: 0, originZ: 0, resolution: 0.1, width: w, height: h, unit: "uSv/h", values: [Float](repeating: 0, count: n),
                               uncertainty: [Float](repeating: 0, count: n), inside: [Bool](repeating: true, count: n))
        var s = RouterSettings(); s.doseLimitMicroSv = limit; s.walkingSpeed = speed
        return RouteGrid(heat: heat, room: room, settings: s)
    }
}

// MARK: - State

enum Mode: String, CaseIterable { case plan = "Get the source out", equipment = "Will the equipment fit?" }
enum CameraKind: String, CaseIterable { case above = "From above", follow = "Follow", eyes = "Stand inside" }

@MainActor final class Model: ObservableObject {
    let place: Hospital
    @Published var mode = Mode.plan { didSet { time = 0; playing = false; refresh() } }
    @Published var camera = CameraKind.above
    // Plan
    @Published var container: V2 { didSet { refresh() } }
    @Published var crew = 1 { didSet { refresh() } }
    @Published var pick = 15.0 { didSet { refresh() } }
    @Published var put = 10.0 { didSet { refresh() } }
    @Published var pole = 2.0 { didSet { refresh() } }
    @Published var speed = 0.5 { didSet { refresh() } }
    @Published var limitMrem = 100.0 { didSet { refresh() } }
    @Published var curies = 120.0 { didSet { refresh() } }
    @Published var run: RetrievalRun?
    @Published var fixes: [RetrievalFix] = []
    @Published var error: String?
    // Equipment
    @Published var machine = EquipmentCatalog.brokk200Plus { didSet { refresh() } }
    @Published var spot = V2(12, 2.6) { didSet { refresh() } }
    @Published var turn = 90.0 { didSet { refresh() } }
    @Published var trip: TripResult?
    @Published var leaving = false
    // Playback
    @Published var time = 0.0
    @Published var playing = false
    @Published var rate = 4.0
    @Published var passedStop = false
    @Published var working = false
    private var asked = 0
    var quiet = false

    init(_ p: Hospital) { place = p; container = p.container; refresh() }

    var limit: Double { limitMrem * 10 }
    var strength: Double { 0.29 * curies * 10_000 }
    var plan: RetrievalPlan {
        var p = RetrievalPlan(door: place.door, source: place.source, sourceRateAt1m: strength, container: container)
        p.crew = crew; p.pickUpSeconds = pick; p.putAwaySeconds = put; p.poleLength = Float(pole); return p
    }
    var placement: EquipmentPlacement { .new(spec: machine, at: spot, yaw: Float(turn) * .pi / 180) }
    var duration: Double { mode == .plan ? run?.duration ?? 0 : trip?.duration ?? 0 }
    var stopTime: Double? { mode == .plan ? run?.problem?.time : nil }
    var stopped: Bool { stopTime.map { !passedStop && time >= $0 - 1e-6 } ?? false }

    func refresh() {
        guard !quiet else { return }
        asked += 1
        let me = asked, plan = plan, place = place, speed = speed, limit = limit, equipment = mode == .equipment, p = placement
        time = 0; playing = false; passedStop = false; leaving = false; working = true
        if equipment { trip = nil }
        DispatchQueue.global(qos: .userInitiated).async {
            var run: RetrievalRun?, fixes: [RetrievalFix] = [], error: String?, trip: TripResult?
            if equipment { trip = EquipmentTrip.check(p, in: place.room, entrance: place.door) } else {
                let grid = place.grid(speed: speed, limit: limit)
                if let c = grid.cell(of: plan.container), grid.isFree(c.col, c.row) {
                    do { run = try RetrievalSimulator.run(plan, grid: grid, room: place.room)
                         if run!.problem != nil { fixes = RetrievalSimulator.fixes(plan, grid: grid, room: place.room) } } catch let e { error = (e as? RetrievalError)?.rawValue ?? "\(e)" }
                } else { error = "The container can't stand there." }
            }
            DispatchQueue.main.async {
                guard me == self.asked else { return }
                if equipment { self.trip = trip } else { self.run = run; self.fixes = fixes; self.error = error }
                self.working = false
            }
        }
    }

    func apply(_ f: RetrievalFix) {
        quiet = true
        container = f.plan.container; crew = f.plan.crew; pick = f.plan.pickUpSeconds; put = f.plan.putAwaySeconds; pole = Double(f.plan.poleLength)
        quiet = false; refresh()
    }

    func press() {
        if playing { playing = false; return }
        if stopped { passedStop = true }
        if time >= duration - 0.01 { time = 0; passedStop = false }
        playing = duration > 0
    }

    func tick(_ dt: Double) {
        guard playing else { return }
        var t = time + dt * rate
        if let s = stopTime, !passedStop, t >= s { t = s; playing = false }
        if t >= duration { t = duration; playing = false }
        time = t
    }
}

// MARK: - The 3D scene

@MainActor final class Stage {
    let view = StageView(frame: .zero)
    let model: Model
    private let world = AnchorEntity(world: .zero), lowWalls = Entity(), fullWalls = Entity(), planThings = Entity(), machineThings = Entity(), ghost = Entity()
    private let camera = PerspectiveCamera(), glow: ModelEntity
    private var people: [PersonFigure] = [], names: [Entity] = []
    private var walked: [[Float]] = []
    private let box = PlanFigures.container(), source = PlanFigures.source()
    private var built: (run: Int, trip: Int) = (0, 0), shownRun: Double = -1, shownTrip = "", lastGlow = -1.0
    private var objects: [Entity] = [], blockedObject: Entity?
    private let closedWalls: [Segment2D]
    private var updates: Any?
    private var spin = Date(), signs: [Entity] = []
    // Camera
    var yaw: Float = 0, pitch: Float = 1.16, far: Float = 20.5, target = V3(8.2, 0, 6.2)
    var eye = V2(12.2, 6.1), look: Float = 0, tilt: Float = -0.12
    var keys: Set<UInt16> = []
    static let stripes = [rgb(0.12, 0.45, 0.95), rgb(0.10, 0.65, 0.35), rgb(0.75, 0.25, 0.75), rgb(0.95, 0.45, 0.10)]

    init(_ m: Model) {
        model = m
        PlanFigures.finish = lit
        let place = m.place, room = place.room
        closedWalls = room.wallSegmentsWithDoorways()
        glow = ModelEntity(mesh: .generatePlane(width: 18, depth: 12), materials: [UnlitMaterial(color: .clear)])
        view.stage = self
        view.environment.background = .color(rgb(0.13, 0.15, 0.18))
        view.scene.addAnchor(world)
        world.addChild(camera); camera.camera.fieldOfViewInDegrees = 50
        for (d, i) in [(V3(-0.5, -1, -0.45), Float(2600)), (V3(0.7, -0.6, 0.6), 1100)] {
            let l = DirectionalLight(); l.light.intensity = i; l.look(at: d, from: .zero, relativeTo: nil)
            if i > 2000 { l.shadow = DirectionalLightComponent.Shadow(maximumDistance: 45, depthBias: 2) }
            world.addChild(l)
        }
        func add(_ size: V3, _ at: V3, _ c: NSColor, _ e: Entity, round: Float = 0) { let b = ModelEntity(mesh: .generateBox(size: size, cornerRadius: round), materials: [lit(c)]); b.position = at; e.addChild(b) }
        // Floor, walls
        add([18, 0.1, 12], [9, -0.052, 6], rgb(0.80, 0.81, 0.80), world)
        add([4, 0.1, 5], [-2.06, -0.056, 6.1], rgb(0.42, 0.44, 0.46), world)
        glow.position = [9, 0.006, 6]; world.addChild(glow)
        let wall = rgb(0.90, 0.90, 0.87), cap = rgb(0.35, 0.40, 0.46), tall = room.wallHeight ?? 2.8, low: Float = 1.0
        func strip(_ s: Segment2D, _ y0: Float, _ y1: Float, _ e: Entity, _ c: NSColor, extra: Float = 0) {
            let d = s.b - s.a, l = simd_length(d), b = ModelEntity(mesh: .generateBox(size: [l + 0.06 + extra, y1 - y0, 0.06 + extra]), materials: [lit(c)])
            b.position = [(s.a.x + s.b.x) / 2, (y0 + y1) / 2, (s.a.y + s.b.y) / 2]
            b.orientation = simd_quatf(angle: atan2(-d.y, d.x), axis: [0, 1, 0]); e.addChild(b)
        }
        for s in closedWalls { strip(s, 0, low, lowWalls, wall); strip(s, low, low + 0.03, lowWalls, cap, extra: 0.01); strip(s, 0, tall, fullWalls, wall) }
        for (s, h) in zip(room.passages, room.passageHeights) {
            let d = simd_normalize(s.b - s.a) * 0.05
            strip(Segment2D(a: s.a + d, b: s.b - d), h, tall, fullWalls, wall)
            strip(s, 0, 0.012, world, rgb(0.55, 0.60, 0.64))
        }
        world.addChild(lowWalls); world.addChild(fullWalls); world.addChild(planThings); world.addChild(machineThings); world.addChild(ghost)
        for (o, f) in zip(place.objects, room.objects) { let e = Stage.furniture(o.kind, o.size); e.position = [f.center.x, 0, f.center.y]; e.orientation = simd_quatf(angle: atan2(-f.axisX.y, f.axisX.x), axis: [0, 1, 0]); world.addChild(e); objects.append(e) }
        for (n, at0) in place.names { let at = n == "Treatment room" ? V2(15.2, 7.9) : (n.hasPrefix("Ward") ? V2(at0.x, 9.0) : (n == "Reception" ? V2(2.5, 3.4) : at0)); world.addChild(Stage.words(n, size: n == "Treatment room" ? 0.30 : 0.36, at: at)) }
        world.addChild(Stage.words("ENTRANCE", size: 0.30, at: V2(-1.4, 7.6), color: rgb(0.85, 0.87, 0.9)))
        planThings.addChild(box.root); planThings.addChild(source)
        for (n, e, y) in [("SOURCE", source, Float(0.55)), ("LEAD CONTAINER", box.root, 1.15)] {
            let t = ModelEntity(mesh: .generateText(n, extrusionDepth: 0.004, font: .systemFont(ofSize: 0.30, weight: .bold)), materials: [UnlitMaterial(color: n == "SOURCE" ? rgb(0.55, 0.02, 0.05) : rgb(0.10, 0.18, 0.40))]), h = Entity()
            t.position.x = -t.model!.mesh.bounds.center.x; h.addChild(t); h.position.y = y; h.name = "sign"; e.addChild(h); signs.append(h)
        }
        updates = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] e in MainActor.assumeIsolated { self?.frame(e.deltaTime) } }
    }

    static func words(_ s: String, size: CGFloat, at: V2, color: NSColor = rgb(0.30, 0.34, 0.38)) -> Entity {
        let m = ModelEntity(mesh: .generateText(s, extrusionDepth: 0.002, font: .systemFont(ofSize: size, weight: .semibold)), materials: [UnlitMaterial(color: color)])
        let b = m.model!.mesh.bounds
        m.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0]); m.position = [at.x - b.center.x, 0.012, at.y + b.center.y]
        return m
    }

    static func furniture(_ kind: String, _ d: V3) -> Entity {
        let e = Entity()
        func add(_ s: V3, _ at: V3, _ c: NSColor, _ r: Float = 0) { let b = ModelEntity(mesh: .generateBox(size: s, cornerRadius: r), materials: [lit(c)]); b.position = at; e.addChild(b) }
        let metal = rgb(0.62, 0.66, 0.70), wood = rgb(0.68, 0.55, 0.40)
        func legs(_ h: Float, _ t: Float = 0.04) { for x in [-1, 1] as [Float] { for z in [-1, 1] as [Float] { add([t, h, t], [x * (d.x / 2 - t), h / 2, z * (d.z / 2 - t)], metal) } } }
        switch kind {
        case "bed":
            legs(d.y * 0.5); add([d.x, 0.08, d.z], [0, d.y * 0.5, 0], metal); add([d.x * 0.94, 0.17, d.z * 0.96], [0, d.y * 0.5 + 0.12, 0], rgb(0.93, 0.95, 0.96), 0.05)
            add([d.x * 0.96, 0.06, d.z * 0.55], [0, d.y * 0.5 + 0.20, -d.z * 0.18], rgb(0.48, 0.68, 0.76), 0.025); add([d.x * 0.6, 0.09, 0.32], [0, d.y * 0.5 + 0.24, d.z * 0.36], .white, 0.04)
            for s in [-1, 1] as [Float] { add([d.x, d.y * (s > 0 ? 1 : 0.8), 0.04], [0, d.y * (s > 0 ? 0.5 : 0.4), s * (d.z / 2 - 0.02)], metal) }
        case "storage":
            for z in [-1, 1] as [Float] { add([d.x, d.y, 0.03], [0, d.y / 2, z * (d.z / 2 - 0.015)], wood) }
            for i in 0...4 { add([d.x, 0.03, d.z], [0, 0.06 + (d.y - 0.08) * Float(i) / 4, 0], wood) }
            for i in 0..<4 { for j in 0..<4 where (i * 3 + j) % 4 != 1 { add([d.x * 0.7, 0.22, d.z / 6], [0, 0.19 + (d.y - 0.08) * Float(i) / 4, (Float(j) - 1.5) * d.z / 4.4], [rgb(0.75, 0.80, 0.85), rgb(0.85, 0.72, 0.52), rgb(0.55, 0.68, 0.74)][(i + j) % 3], 0.01) } }
        case "chair":
            legs(d.y * 0.5); add([d.x, 0.06, d.z], [0, d.y * 0.5, 0], rgb(0.30, 0.45, 0.58), 0.02); add([d.x, d.y * 0.5, 0.05], [0, d.y * 0.75, d.z / 2 - 0.03], rgb(0.30, 0.45, 0.58), 0.02)
        case "sink": add([d.x, d.y - 0.05, d.z], [0, (d.y - 0.05) / 2, 0], .white); add([d.x, 0.05, d.z], [0, d.y - 0.025, 0], metal)
        default: legs(d.y); add([d.x, 0.05, d.z], [0, d.y - 0.025, 0], wood, 0.01)
        }
        return e
    }

    // MARK: Every frame

    private func frame(_ dt: Double) {
        model.tick(min(dt, 0.1))
        moveCamera(Float(min(dt, 0.1)))
        planThings.isEnabled = model.mode == .plan; machineThings.isEnabled = model.mode == .equipment; ghost.isEnabled = model.mode == .equipment
        glow.isEnabled = model.mode == .plan
        lowWalls.isEnabled = model.camera != .eyes; fullWalls.isEnabled = model.camera == .eyes
        if model.mode == .plan { showPlan() } else { showMachine() }
    }

    private static func sample(_ p: RetrievalPerson, _ t: Double) -> (at: V2, dose: Double, step: RetrievalStep, index: Int, part: Float) {
        guard let n = p.keyframes.firstIndex(where: { $0.time > t }) else { let l = p.keyframes.last!; return (l.position, l.dose, .out, p.keyframes.count - 1, 0) }
        guard n > 0 else { return (p.keyframes[0].position, 0, p.keyframes[0].step, 0, 0) }
        let a = p.keyframes[n - 1], b = p.keyframes[n], g = (t - a.time) / (b.time - a.time)
        return (a.position + (b.position - a.position) * Float(g), a.dose + (b.dose - a.dose) * g, a.step, n - 1, Float(g))
    }
    static func dose(_ p: RetrievalPerson, _ t: Double) -> (Double, RetrievalStep) { let s = sample(p, t); return (s.dose, s.step) }

    static func sourceAt(_ r: RetrievalRun, _ t: Double) -> (V2, Bool) {
        guard let n = r.source.firstIndex(where: { $0.time > t }), n > 0 else { let l = t <= 0 ? r.source[0] : r.source.last!; return (l.position, l.inContainer) }
        let a = r.source[n - 1], b = r.source[n]
        return (a.position + (b.position - a.position) * Float((t - a.time) / (b.time - a.time)), false)
    }

    private func showPlan() {
        box.root.position = [model.container.x, 0, model.container.y]
        guard let run = model.run else { people.forEach { $0.root.isEnabled = false; $0.poleEntity.isEnabled = false }; source.position = [model.place.source.x, 0.1, model.place.source.y]; box.lid.position = [0, 0.62, 0]; updateGlow(model.place.source, false, 0); return }
        let id = run.duration + run.highestDose * 1000 + Double(run.people.count)
        if id != shownRun {
            shownRun = id; lastGlow = -1
            for p in people { p.root.removeFromParent(); p.poleEntity.removeFromParent() }
            people = run.people.map { PersonFigure(stripe: Stage.stripes[($0.number - 1) % 4]) }
            glow.components.set(ModelSortGroupComponent(group: order, order: 0))         // floor colors first, then the shadows
            for p in people { p.shadow.components.set(ModelSortGroupComponent(group: order, order: 1)) }
            for p in people { planThings.addChild(p.root); planThings.addChild(p.poleEntity) }
            walked = run.people.map { p in p.keyframes.indices.reduce(into: [Float]()) { $0.append($1 == 0 ? 0 : $0[$1 - 1] + simd_distance(p.keyframes[$1 - 1].position, p.keyframes[$1].position)) } }
        }
        let t = model.time, (s, inside) = Stage.sourceAt(run, t)
        // The source: on the floor, lifted on the pole, then down into the container
        var height: Float = 0.08
        let holding = run.people.contains { let k = Stage.sample($0, t).step; return k == .carrying || k == .puttingAway }
        if holding, let who = run.people.first(where: { let k = Stage.sample($0, t).step; return k == .carrying || k == .puttingAway }) {
            let last = run.source.last!.time
            height = RetrievalRun.carryHeight(at: t, in: model.place.room) { let u = min(max($0, 0), last - 0.01); return (Stage.sample(who, u).at, Stage.sourceAt(run, u).0) }
        }
        let near = simd_distance(s, model.container)
        let end = run.source.last!.time
        if t < end, t > end - model.put, holding { let f = Float((t - (end - model.put)) / model.put); height = height + (1 - height) * min(f * 2, 1) * (f < 0.8 ? 1 : (1 - f) / 0.2 * 0.6 + 0.4) }
        source.isEnabled = !inside
        source.position = [s.x, height, s.y]
        let pulse = 1 + 0.12 * Float(sin(Date().timeIntervalSince(spin) * 5)); signs.forEach { $0.isEnabled = model.camera == .above; $0.setOrientation(camera.orientation(relativeTo: nil), relativeTo: nil) }
        source.children.forEach { if $0.name != "sign" { $0.scale = V3(repeating: pulse * (model.camera == .above ? 1.4 : 1)) } }
        // Lid: beside the container until the source is in
        box.lid.position = inside ? [0, 0.62, 0] : [0.0, 0.62 + 0.0, 0]
        box.lid.isEnabled = inside || near > 0.0 && t < end - model.put || t == 0
        for (k, p) in run.people.enumerated() {
            let fig = people[k], q = Stage.sample(p, t), frames = p.keyframes
            var at = q.at, speed: Float = 0, far = walked[k][q.index]
            if q.index + 1 < frames.count { let d = simd_distance(frames[q.index].position, frames[q.index + 1].position); far += d * q.part; if d > 1e-4 { speed = Float(model.speed) } }
            // Facing: averaged over 1.4 s, so nobody snaps around. Working: towards the source. Carrying: the way they walk, turned a little to the pole
            func face(_ u: Double) -> V2 {
                let u = min(max(u, 0), frames.last!.time), w = Stage.sample(p, u), src = Stage.sourceAt(run, u).0
                if w.step == .waiting { return V2(1, 0) }; if w.step == .out { return V2(-1, 0) }
                let go = Stage.sample(p, min(u + 0.4, frames.last!.time)).at - Stage.sample(p, max(u - 0.4, 0)).at, pole = simd_normalize(src - w.at + V2(1e-4, 0))
                let ahead = simd_length(go) > 0.05 ? simd_normalize(go) : pole
                if [.pickingUp, .grabbing, .settingDown, .puttingAway].contains(w.step) { return pole }
                return w.step == .carrying ? simd_normalize(ahead + pole * 0.45 + V2(1e-4, 0)) : ahead
            }
            let ahead = (0..<9).reduce(V2.zero) { $0 + face(t + (Double($1) / 8 - 0.5) * 1.4) }
            // Waiting people stand next to each other and join the path in the first meters; finished people stand outside
            let slot = V2(0, (Float(k) - Float(run.people.count - 1) / 2) * 0.6)
            if q.step == .waiting || q.step == .walkingIn { at += slot * max(0, 1 - far / 2) }
            if q.step == .out { let f = Float(min((t - frames.last!.time) * model.speed / 1.6, 1)); at = simd_mix(at, V2(-1.1, at.y) + slot, V2(repeating: f)); if f < 1 { speed = Float(model.speed); far += 1.6 * f } }
            if [.walkingIn, .walkingOut].contains(q.step), simd_length(ahead) > 1e-3 {
                let other = run.people.indices.filter { $0 != k }.map { Stage.sample(run.people[$0], t) }.filter { $0.step != .out && $0.step != .waiting }.map { simd_distance($0.at, q.at) }.min() ?? 9
                let h = simd_normalize(ahead); at = RoomLayout.walk(from: at, by: V2(-h.y, h.x) * 0.32 * max(0, min(1, (2.2 - other))), blockers: blockers)
            }
            let working = [.pickingUp, .grabbing, .carrying, .settingDown, .puttingAway].contains(q.step)
            fig.root.isEnabled = true
            fig.pose(at: [at.x, 0, at.y], heading: simd_length(ahead) > 1e-3 ? simd_normalize(ahead) : V2(1, 0), walked: far, speed: speed, poleTo: working ? [s.x, height, s.y] : nil, busy: Float(t))
            let over = q.dose > run.limit * 1.0001 || (run.problem.map { $0.person == p.number && t >= $0.time - 1e-6 } ?? false)
            fig.alarm(over)
        }
        updateGlow(s, inside, t)
    }

    /// The radiation on the floor right now, from the same formula and walls as the engine. New picture about 12 times a second
    private func updateGlow(_ s: V2, _ inside: Bool, _ t: Double) {
        let stamp = (Double(s.x) * 1000).rounded() + (Double(s.y) * 1000).rounded() * 1e6 + (inside ? 0.5 : 0)
        guard stamp != lastGlow, Date().timeIntervalSince(glowTime) > 0.08 else { return }
        lastGlow = stamp; glowTime = Date()
        let w = 270, h = 180, room = model.place.room, strength = model.strength * (inside ? LeadShield.transmission(thickness: model.plan.containerLead) : 1)
        var px = [UInt8](repeating: 0, count: w * h * 4)
        px.withUnsafeMutableBufferPointer { b in
            nonisolated(unsafe) let out = b
            DispatchQueue.concurrentPerform(iterations: h) { y in
                for x in 0..<w {
                    let p = V2((Float(x) + 0.5) * 18 / Float(w), (Float(y) + 0.5) * 12 / Float(h)), r = max(Double(simd_distance(p, s)), 0.3)
                    let v = strength * room.transmission(from: V3(s.x, 1, s.y), to: V3(p.x, 1, p.y)) / (r * r)       // uSv/h
                    let (c, a) = Stage.color(v); let i = (y * w + x) * 4
                    out[i] = UInt8(c.x * 255); out[i + 1] = UInt8(c.y * 255); out[i + 2] = UInt8(c.z * 255); out[i + 3] = UInt8(a * 255)
                }
            }
        }
        guard let data = CGDataProvider(data: Data(px) as CFData), let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return }
        if let old = texture { try? old.replace(withImage: img, options: .init(semantic: .color)) } else if let new = try? TextureResource(image: img, options: .init(semantic: .color)) {
            texture = new
            var m = UnlitMaterial(); m.color = .init(tint: .white, texture: .init(new)); m.blending = .transparent(opacity: 1.0); glow.model!.materials = [m]
        }
    }
    private let order = ModelSortGroup()
    private var glowTime = Date.distantPast, texture: TextureResource?

    /// mrem/h bands shared with the legend
    nonisolated static let bands: [(from: Double, name: String, color: SIMD3<Double>, alpha: Double)] = [
        (10, "1", SIMD3(1.0, 0.93, 0.45), 0.8), (100, "10", SIMD3(1.0, 0.75, 0.20), 0.85), (1000, "100", SIMD3(0.97, 0.47, 0.10), 0.9), (10_000, "1,000", SIMD3(0.82, 0.13, 0.10), 0.92), (100_000, "10,000", SIMD3(0.42, 0.02, 0.18), 0.95)]
    nonisolated static func color(_ v: Double) -> (SIMD3<Double>, Double) {
        guard v >= bands[0].from else { return (.zero, 0) }
        let l = log10(v / 10), i = min(Int(l), 4), f = i < 4 ? l - Double(i) : 0, a = bands[i], b = bands[min(i + 1, 4)]
        return (a.color + (b.color - a.color) * f, a.alpha + (b.alpha - a.alpha) * f)
    }

    private func showMachine() {
        let p = model.placement, c = p.spec!.configurations[0], key = "\(p.specId) \(p.x) \(p.z) \(p.yaw) \(model.trip.map { "\($0.duration) \($0.arrives)" } ?? "-")"
        if key != shownTrip {
            shownTrip = key
            machineThings.children.removeAll(); ghost.children.removeAll()
            let m = Entity(); m.name = "machine"; m.addChild(Stage.relit(EquipmentModels.make(p.spec!, c))); machineThings.addChild(m)
            let mark = EquipmentLayer.footprintOutline(c, model.trip?.arrives == false ? EquipmentLayer.issueColor : EquipmentLayer.okColor)
            mark.position = [p.x, 0.02, p.z]; mark.orientation = simd_quatf(angle: p.yaw, axis: [0, 1, 0]); ghost.addChild(mark)
            for (a, b) in zip(model.trip?.path ?? [], (model.trip?.path ?? []).dropFirst()) where hypot(b.x - a.x, b.z - a.z) > 0.02 {
                ghost.addChild(EquipmentModels.bar([a.x, 0.02, a.z], [b.x, 0.02, b.z], thick: [0.01, 0.05], rgb(0.45, 0.35, 0.95)))
            }
            blockedObject?.children.first { $0.name == "red" }?.removeFromParent(); blockedObject = nil
            if case .object(let i)? = model.trip?.blockedBy { let r = objects[i], d = model.place.objects[i].size; var m = UnlitMaterial(color: .red); m.blending = .transparent(opacity: 0.45)
                let b = ModelEntity(mesh: .generateBox(size: d + 0.06), materials: [m]); b.name = "red"; b.position.y = d.y / 2; r.addChild(b); blockedObject = r }
        }
        guard let trip = model.trip, let m = machineThings.children.first else { return }
        let t = model.leaving ? trip.duration - model.time : model.time
        let q = trip.pose(at: t) ?? TripPose(x: p.x, z: p.z, yaw: p.yaw, time: 0)
        m.position = [q.x, 0, q.z]; m.orientation = simd_quatf(angle: q.yaw, axis: [0, 1, 0])
        let stuck = !trip.arrives && model.time >= trip.duration - 0.01
        if stuck != (m.children.count > 1) {
            if stuck { var r = UnlitMaterial(color: .red); r.blending = .transparent(opacity: 0.30); let b = ModelEntity(mesh: .generateBox(size: [c.length + 0.1, c.height, c.width + 0.1]), materials: [r]); b.position = [(c.minX + c.maxX) / 2, c.height / 2, 0]; m.addChild(b) } else { m.children[1].removeFromParent() }
        }
    }
    static func relit(_ e: Entity) -> Entity {
        if let m = e as? ModelEntity, let u = m.model?.materials.first as? UnlitMaterial { m.model!.materials = [lit(u.color.tint)] }
        e.children.forEach { _ = relit($0) }; return e
    }

    // MARK: Camera

    /// Whoever is busy right now
    private var focus: (V2, V2)? {
        if model.mode == .equipment { return model.trip?.pose(at: model.leaving ? model.trip!.duration - model.time : model.time).map { (V2($0.x, $0.z), V2(cos($0.yaw), -sin($0.yaw))) } }
        guard let run = model.run else { return nil }
        let t = model.time
        let p = run.people.first { ![.waiting, .out].contains(Stage.sample($0, t).step) } ?? run.people.first!
        let a = Stage.sample(p, max(t - 1, 0)).at, b = Stage.sample(p, min(t + 1, p.keyframes.last!.time)).at
        return (Stage.sample(p, t).at, simd_distance(a, b) > 0.1 ? simd_normalize(b - a) : .zero)
    }
    private var followYaw: Float = 0
    private func moveCamera(_ dt: Float) {
        switch model.camera {
        case .above:
            let d = V3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
            camera.look(at: target, from: target + d * far, relativeTo: nil)
        case .follow:
            guard let (at, way) = focus else { return }
            if simd_length(way) > 0 { followYaw += remainder(atan2(-way.x, -way.y) - followYaw, 2 * .pi) * min(dt * 1.5, 1) }
            let a = followYaw + yaw, t = V3(at.x, 1.0, at.y)
            let away: Float = model.mode == .equipment ? 6 : 4.2
            camera.look(at: t, from: t + V3(sin(a) * away * 0.75, away * 0.85, cos(a) * away * 0.75), relativeTo: nil)
        case .eyes:
            var step = V2.zero; let f = V2(cos(look), sin(look))
            if !keys.isDisjoint(with: [13, 126]) { step += f }; if !keys.isDisjoint(with: [1, 125]) { step -= f }
            if keys.contains(2) { step += V2(-f.y, f.x) }; if keys.contains(0) { step -= V2(-f.y, f.x) }
            if keys.contains(123) { look -= dt * 1.6 }; if keys.contains(124) { look += dt * 1.6 }
            if simd_length(step) > 0 { eye = RoomLayout.walk(from: eye, by: simd_normalize(step) * 1.6 * dt, blockers: blockers) }
            let from = V3(eye.x, 1.6, eye.y)
            camera.look(at: from + V3(cos(look) * cos(tilt), sin(tilt), sin(look) * cos(tilt)), from: from, relativeTo: nil)
        }
    }
    private lazy var blockers = model.place.room.blockingSegments()

    func drag(_ dx: Float, _ dy: Float) {
        if model.camera == .eyes { look -= dx * 0.005; tilt = min(max(tilt + dy * 0.004, -1.2), 1.2) } else { yaw -= dx * 0.006; pitch = min(max(pitch + dy * 0.005, 0.25), 1.55) }
    }
    func zoom(_ d: Float) { far = min(max(far * (1 - d * 0.01), 3), 30) }
    func tap(_ p: CGPoint) {
        guard model.camera == .above, let r = view.ray(through: p), r.direction.y < -0.01 else { return }
        let q = r.origin + r.direction * (-r.origin.y / r.direction.y)
        guard q.x > 0, q.x < 18, q.z > 0, q.z < 12 else { return }
        if model.mode == .plan { model.container = V2(q.x, q.z) } else { model.spot = V2(q.x, q.z) }
    }
}

final class StageView: ARView {
    weak var stage: Stage?
    private var moved: CGFloat = 0
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with e: NSEvent) { moved = 0; window?.makeFirstResponder(self) }
    override func mouseDragged(with e: NSEvent) { moved += abs(e.deltaX) + abs(e.deltaY); stage?.drag(Float(e.deltaX), Float(e.deltaY)) }
    override func mouseUp(with e: NSEvent) { if moved < 4 { stage?.tap(convert(e.locationInWindow, from: nil)) } }
    override func scrollWheel(with e: NSEvent) { stage?.zoom(Float(e.scrollingDeltaY)) }
    override func keyDown(with e: NSEvent) { if e.keyCode == 49 { stage?.model.press() } else { stage?.keys.insert(e.keyCode) } }
    override func keyUp(with e: NSEvent) { stage?.keys.remove(e.keyCode) }
}
struct StageHolder: NSViewRepresentable { let stage: Stage; func makeNSView(context: Context) -> ARView { stage.view }; func updateNSView(_ v: ARView, context: Context) {} }

// MARK: - Controls

struct Panel: View {
    @ObservedObject var m: Model
    let red = Color(nsColor: rgb(0.80, 0.16, 0.12)), green = Color(nsColor: rgb(0.08, 0.50, 0.28)), amber = Color(nsColor: rgb(0.72, 0.45, 0.0)), blue = Color(nsColor: rgb(0.16, 0.42, 0.80))

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("", selection: $m.mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented).labelsHidden()
            if m.mode == .plan { plan } else { equipment }
            Spacer(minLength: 0)
            Text(m.mode == .plan ? "SIMULATED. Made-up hospital, estimated times. The limit is an example you choose. The suit does not stop this radiation. Not counted: backup people, a dropped source, contamination, moving the container through the building. For planning and practice, not permission to go in. The team decides." : "SIMULATED. Made-up hospital. For planning, not proof that it fits. The team decides.").font(.system(size: 11)).foregroundStyle(.secondary)
        }.padding(18).frame(width: 340).frame(maxHeight: .infinity, alignment: .top).background(Color(nsColor: rgb(0.97, 0.97, 0.96))).environment(\.colorScheme, .light).foregroundStyle(.black)
    }

    func verdict(_ title: String, _ text: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) { Text(title).font(.system(size: 17, weight: .bold)); Text(text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true) }
            .foregroundStyle(.white).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(c, in: RoundedRectangle(cornerRadius: 8))
    }
    func slide(_ name: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, _ step: Double, _ unit: String, _ places: Int = 0) -> some View {
        HStack { Text(name).font(.system(size: 12)).frame(width: 118, alignment: .leading); Slider(value: v, in: r, step: step).controlSize(.small); Text(String(format: "%.\(places)f \(unit)", v.wrappedValue)).font(.system(size: 12)).monospacedDigit().frame(width: 66, alignment: .trailing) }
    }

    @ViewBuilder var plan: some View {
        Text("A \(Int(m.curies)) Ci cesium-137 source is loose in the treatment room. Get it into the lead container with nobody over \(Int(m.limitMrem)) mrem.").font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        if m.working { verdict("Checking...", "Playing the plan through.", .gray) } else if let e = m.error { verdict("Can't do that", e, red) } else if let r = m.run {
            if let b = r.problem {
                let who = r.people.count > 1 ? "Person \(b.person)" : "They"
                let near = b.metersLeftToCarry.map { ", \(Int(max($0, 1).rounded())) m short of the container" } ?? ""
                if m.stopped { verdict("Simulation: set it down and leave", "\(dim(b.shareOfLimit * r.limit)) of \(dim(r.limit)) mrem used. Walking out takes the rest.", red) }
                else { verdict("This plan breaks", "\(who) would go over \(dim(r.limit)) mrem while \(b.overStep.inWords)\(near)." + (b.time > 0 && b.shareOfLimit > 0 ? " Latest turn-back: \(dim(b.shareOfLimit * r.limit)) mrem. Set yours lower, before they go in." : " They should not go in."), red) }
            } else {
                let tight = r.margin < 0.25, percent = Int(r.margin * 100)
                verdict(tight ? "Fits the limit, little to spare" : "Fits the limit in this simulation", "Highest: \(dim(r.highestDose)) of \(dim(r.limit)) mrem. " + (percent < 1 ? "No room for error." : "It breaks if the source is \(percent)% stronger\(m.slack.map { ", or picking it up takes \($0) s longer" } ?? "")."), tight ? amber : green)
                if r.needsSomeoneElseToPlace { Text("Someone else has to put the container there: \(dim(r.placingDose)) mrem. The same person doing both would go over.").font(.system(size: 12, weight: .semibold)).foregroundStyle(amber).fixedSize(horizontal: false, vertical: true) }
            }
            if !m.fixes.isEmpty {
                Text("Try a fix (mrem: highest person, everyone together)").font(.system(size: 12, weight: .semibold))
                ForEach(m.fixes.indices, id: \.self) { i in let f = m.fixes[i]
                    Button { m.apply(f) } label: { HStack { Text(f.title); Spacer(); Text("\(dim(f.highestDose)) highest, \(dim(f.totalDose)) total") }.font(.system(size: 12)).frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).tint(blue)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(r.people.indices, id: \.self) { i in let d = Stage.dose(r.people[i], m.time)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack { Circle().fill(Color(nsColor: Stage.stripes[i % 4])).frame(width: 9, height: 9); Text("Person \(i + 1): \(d.1.inWords)"); Spacer(); Text("\(dim(d.0)) / \(dim(r.limit)) mrem").monospacedDigit() }.font(.system(size: 13))
                        GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(.black.opacity(0.1)); Capsule().fill(d.0 > r.limit ? red : Color(nsColor: rgb(0.95, 0.55, 0.1))).frame(width: g.size.width * min(d.0 / r.limit, 1)) } }.frame(height: 7)
                    }
                }
                Text("Everyone together: \(dim(r.totalDose)) mrem, with \(r.placingDose < 10 ? "under 1" : dim(r.placingDose)) for putting the container there").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } else { ProgressView() }
        Divider()
        Text("Your numbers (click the floor to move the container)").font(.system(size: 13, weight: .semibold))
        slide("Source", $m.curies, 10...300, 10, "Ci"); slide("Limit, each person", $m.limitMrem, 50...1000, 50, "mrem")
        HStack { Text("People available").font(.system(size: 12)).frame(width: 118, alignment: .leading); Picker("", selection: $m.crew) { ForEach(1...4, id: \.self) { Text("\($0)") } }.pickerStyle(.segmented).labelsHidden() }
        slide("Picking it up", $m.pick, 5...60, 5, "s"); slide("Putting it away", $m.put, 5...60, 5, "s"); slide("Pole", $m.pole, 1...4, 0.5, "m", 1); slide("Walking speed", $m.speed, 0.5...1.2, 0.1, "m/s", 1)
    }

    @ViewBuilder var equipment: some View {
        Text("Pick a machine and where you want it. It drives in from the entrance, or shows where it gets stuck.").font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        Picker("", selection: Binding(get: { m.machine.id }, set: { m.machine = EquipmentCatalog.spec($0)! })) { ForEach(EquipmentCatalog.all, id: \.id) { Text($0.name).tag($0.id) } }.labelsHidden()
        let c = m.machine.configurations[0]
        Text(String(format: "%.2f m long, %.2f m wide, %.2f m tall", c.length, c.width, c.height)).font(.system(size: 12)).foregroundStyle(.secondary)
        if let t = m.trip { verdict(t.arrives ? "It gets there" : "It can't get there", t.arrives ? "And back out the same way." : t.message, t.arrives ? green : red) } else { verdict("Checking...", "Looking for a way in.", .gray) }
        Text("Send it to").font(.system(size: 13, weight: .semibold))
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
            ForEach(Model.goals, id: \.0) { g in Button { m.send(g) } label: { Text(g.0).frame(maxWidth: .infinity) } }
        }
        Text("or click the floor").font(.system(size: 12)).foregroundStyle(.secondary)
        slide("Turn it", $m.turn, 0...345, 15, "°")
        if m.trip?.arrives == true { Button(m.leaving ? "Drive it in" : "Drive it back out") { m.leaving.toggle(); m.time = 0; m.playing = true } }
        Text("Plans for 5 cm free on every side. Can't check floor strength, slopes or elevators.").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
extension Model {
    /// How many seconds longer the pick-up can take before a one-person plan goes over
    var slack: Int? {
        guard let r = run, r.people.count == 1, let d = r.people[0].doseByStep[.pickingUp], d > 0 else { return nil }
        let s = Int((r.limit - r.highestDose) / (d / pick)); return s >= 1 ? s : nil
    }
    static let goals: [(String, V2, Double)] = [("Treatment room", V2(14, 8.9), 270), ("Supplies", V2(12, 2.6), 90), ("Exam room", V2(7.4, 2.6), 90), ("Ward A", V2(3, 8.6), 0), ("Ward B", V2(9, 8.6), 0), ("Hallway", V2(9, 6.1), 0)]
    func send(_ g: (String, V2, Double)) { quiet = true; spot = g.1; turn = g.2; quiet = false; refresh() }
}

struct Main: View {
    @ObservedObject var m: Model; let stage: Stage
    var body: some View {
        HStack(spacing: 0) {
            Panel(m: m)
            VStack(spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    StageHolder(stage: stage)
                    Picker("", selection: $m.camera) { ForEach(CameraKind.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented).labelsHidden().frame(width: 290).padding(12)
                }
                HStack(spacing: 12) {
                    if m.stopped { Button("See what happens") { m.press() }.controlSize(.large).buttonStyle(.bordered) } else { Button { m.press() } label: { Label(m.playing ? "Pause" : "Play", systemImage: m.playing ? "pause.fill" : "play.fill").frame(minWidth: 74) }.controlSize(.large).keyboardShortcut(.defaultAction) }
                    Slider(value: Binding(get: { m.time }, set: { m.playing = false; m.time = $0; m.passedStop = m.stopTime.map { s in m.time > s } ?? false }), in: 0...max(m.duration, 0.1))
                    Text(String(format: "%d:%02d", Int(m.time) / 60, Int(m.time) % 60)).monospacedDigit()
                    Picker("", selection: $m.rate) { Text("1x").tag(1.0); Text("4x").tag(4.0); Text("8x").tag(8.0) }.pickerStyle(.segmented).labelsHidden().frame(width: 120)
                    if m.mode == .plan { HStack(spacing: 5) { Text("Dose rate on the floor, mrem/h"); ForEach(Stage.bands.indices, id: \.self) { i in let b = Stage.bands[i]; HStack(spacing: 2) { RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: rgb(b.color.x, b.color.y, b.color.z))).frame(width: 11, height: 11); Text(b.name) } } }.font(.system(size: 11)) }
                }.padding(.horizontal, 14).padding(.vertical, 10).background(Color(nsColor: rgb(0.20, 0.22, 0.25))).environment(\.colorScheme, .dark).foregroundStyle(.white)
            }
        }
    }
}

// MARK: - Start

final class Delegate: NSObject, NSApplicationDelegate { func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true } }

MainActor.assumeIsolated {
    let app = NSApplication.shared, delegate = Delegate(), scripted = CommandLine.arguments.contains("--script")
    app.setActivationPolicy(scripted ? .accessory : .regular); app.delegate = delegate
    let menu = NSMenu(), item = NSMenuItem(); menu.addItem(item); item.submenu = NSMenu(); item.submenu!.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); app.mainMenu = menu
    let model = Model(try! Hospital(folder: URL(fileURLWithPath: "data/mini_hospital"))), stage = Stage(model)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1360, height: 860), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    window.title = "Scan-to-Plan: Play the plan (SIMULATED)"; window.contentView = NSHostingView(rootView: Main(m: model, stage: stage)); window.center()
    if scripted { window.orderFrontRegardless() } else { window.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true) }

    if scripted {
        /// {"mode":"plan|equipment","container":[x,z],"crew":n,"pick":s,"put":s,"pole":m,"speed":m/s,"machine":"id","spot":[x,z],"turn":deg,"time":s|"stop"|"end","camera":"above|follow|eyes","eye":[x,z,look],"view":[yaw,pitch,far],"shot":"file.png"}
        /// also "limit": mrem, "curies": Ci
        @MainActor func handle(_ q: [String: Any]) async {
            func n(_ k: String) -> Double? { (q[k] as? NSNumber)?.doubleValue }
            if let v = q["mode"] as? String { model.mode = v == "plan" ? .plan : .equipment }
            model.quiet = true
            if q["container"] != nil { model.container = p2(q["container"]) }
            if let v = n("crew") { model.crew = min(max(Int(v), 1), 4) }
            if let v = n("pick") { model.pick = v }; if let v = n("put") { model.put = v }; if let v = n("pole") { model.pole = v }; if let v = n("speed") { model.speed = v }; if let v = n("limit") { model.limitMrem = v }; if let v = n("curies") { model.curies = v }
            if let v = q["machine"] as? String, let s = EquipmentCatalog.spec(v) { model.machine = s }
            if q["spot"] != nil { model.spot = p2(q["spot"]) }; if let v = n("turn") { model.turn = v }
            model.quiet = false
            if !Set(q.keys).isDisjoint(with: ["mode", "container", "crew", "pick", "put", "pole", "speed", "limit", "curies", "machine", "spot", "turn"]) || model.working { model.refresh() }
            while model.working { try? await Task.sleep(for: .milliseconds(20)) }
            if let v = q["camera"] as? String { model.camera = v == "above" ? .above : (v == "follow" ? .follow : .eyes) }
            if let e = (q["eye"] as? [NSNumber])?.map(\.floatValue), e.count == 3 { stage.eye = V2(e[0], e[1]); stage.look = e[2] }
            if let e = (q["view"] as? [NSNumber])?.map(\.floatValue), e.count == 3 { stage.yaw = e[0]; stage.pitch = e[1]; stage.far = e[2] }
            if let v = q["time"] { model.passedStop = false; model.time = (v as? String) == "stop" ? (model.stopTime ?? model.duration) : ((v as? String) == "end" ? model.duration : (v as! NSNumber).doubleValue); if let s = model.stopTime { model.passedStop = model.time > s } }
            var o: [String: Any] = ["time": model.time, "duration": model.duration]
            if model.mode == .plan { o["error"] = model.error; if let r = model.run { o["highest_mrem"] = r.highestDose / 10; o["crew_mrem"] = r.crewDose / 10; o["people"] = r.people.count; o["placing_mrem"] = r.placingDose / 10; o["problem"] = r.problem?.message; o["stop"] = model.stopTime; o["fixes"] = model.fixes.map { "\($0.title): highest \(dim($0.highestDose)), crew \(dim($0.crewDose)) mrem" } } }
            else if let t = model.trip { o["arrives"] = t.arrives; o["message"] = t.message }
            if let path = q["shot"] as? String {
                try? await Task.sleep(for: .milliseconds(model.camera == .follow ? 2500 : 700))
                let root = window.contentView!, rep = root.bitmapImageRepForCachingDisplay(in: root.bounds)!
                root.cacheDisplay(in: root.bounds, to: rep)
                let three: NSImage? = await withCheckedContinuation { c in stage.view.snapshot(saveToHDR: false) { c.resume(returning: $0) } }
                let all = NSImage(size: root.bounds.size); all.lockFocus(); rep.draw(in: root.bounds)
                var f = stage.view.convert(stage.view.bounds, to: root); if root.isFlipped { f.origin.y = root.bounds.height - f.maxY }
                three?.draw(in: f); all.unlockFocus()
                if let d = all.tiffRepresentation, let b = NSBitmapImageRep(data: d) { try? b.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
                o["shot"] = path
            }
            print(String(data: try! JSONSerialization.data(withJSONObject: o, options: .sortedKeys), encoding: .utf8)!); fflush(stdout)
        }
        Task.detached {
            while let line = readLine() { if let q = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] { nonisolated(unsafe) let q = q; await handle(q) } else { print("{\"error\":\"not JSON\"}"); fflush(stdout) } }
            await MainActor.run { NSApplication.shared.terminate(nil) }
        }
    }
    app.run()
    _ = delegate
}
