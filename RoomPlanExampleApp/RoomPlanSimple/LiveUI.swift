/*
Scan-to-Plan addition.

Live workspace, what you see of it: your teammates in the room (LivePeople), the Join screen, asking for your name.
The connection is LiveSession.swift, what gets sent is LiveShare.swift.
*/

import RealityKit
import UIKit
import simd

extension Notification.Name {
    /// The Workspace put someone else's tags in the file. Walkthrough, on top of it, draws them again.
    static let liveTagsChanged = Notification.Name("liveTagsChanged")
}

/// The other people, drawn in the room: a small floating robot where their eyes are, a faint beam the way they look,
/// and a glowing dot on the thing they look at.
/// Lives in the room's own frame, so it's right at any model size, also inside the room (Walkthrough).
@MainActor
final class LivePeople {
    static let layerName = "LivePeople"
    private static let colors: [UIColor] = [.systemPink, .systemBlue, .systemPurple, .systemIndigo, .magenta, .black]     // nothing the heat map, furniture or tags use
    private let layer = Entity()
    private var figures: [String: LiveFigure] = [:]
    private let surfaces: MeasureSurfaces?

    init(floorY: Float, room: URL) {
        surfaces = try? MeasureSurfaces.load(from: room, floorY: floorY)
        layer.name = Self.layerName
    }

    /// The same color on every device: it comes from the name
    static func color(_ name: String) -> UIColor { colors[name.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) % 9973 } % colors.count] }

    /// Tells the others where you are and what's in the middle of your screen
    func share(eye: SIMD3<Float>, look: SIMD3<Float>, inside: Bool, equipment: [MeasureBox]) {
        guard simd_length(look) > 1e-6 else { return }
        let look = simd_normalize(look)
        let spot = surfaces?.lookedAt(from: eye, direction: look, inside: inside, extra: equipment)
        LiveSession.shared.send(LivePose(eye: eye, look: look, looksAt: spot, isInside: inside))
    }

    /// Every frame. `eye`: your own eyes in the room's frame, for turning the names to you. `inside`: you're in Walkthrough.
    func update(in room: Entity, eye: SIMD3<Float>, inside: Bool) {
        if layer.parent !== room { room.addChild(layer) }
        let now = ProcessInfo.processInfo.systemUptime
        // Quiet for a while (app in the background, bad connection): better not shown than shown in the wrong place
        let people = LiveSession.shared.people.filter { $0.value.pose != nil && Date().timeIntervalSince($0.value.seen) < 5 }
        for (peer, figure) in figures where people[peer] == nil {
            figure.root.removeFromParent()
            figures[peer] = nil
        }
        for (peer, person) in people {
            guard let pose = person.track.pose(now: now) else { continue }
            let figure = figures[peer] ?? LiveFigure(person.name, Self.color(person.name))
            if figures[peer] == nil {
                figures[peer] = figure
                layer.addChild(figure.root)
            }
            figure.show(pose, eye: eye, inside: inside)
        }
    }
}

/// One teammate: round head with a dark visor, a body that tapers to a point and floats just below it.
/// Lit materials crashed on the big scan (see RoomModelBuilder), so the round shading is painted on.
@MainActor
final class LiveFigure {
    let root = Entity()
    private let robot = Entity(), head = Entity(), body = Entity(), sign = Entity(), dot = Entity()
    private let beam: ModelEntity

    init(_ name: String, _ color: UIColor) {
        let glow = Self.mix(color, .white, 0.45)
        let egg: [(r: Float, y: Float)] = (0...16).map { i in
            let a = Float(i) / 16 * Float.pi
            return (r: 0.155 * sin(a), y: 0.01 + 0.125 * cos(a))
        }
        head.addChild(Self.round(egg, .white))
        head.addChild(ModelEntity(mesh: Self.visor(width: 0.95, height: 0.52, lift: 1.04), materials: [UnlitMaterial(color: UIColor(white: 0.06, alpha: 1))]))
        head.addChild(ModelEntity(mesh: Self.visor(width: 0.6, height: 0.13, lift: 1.08), materials: [UnlitMaterial(color: glow)]))
        body.addChild(Self.round([(0, -0.15), (0.09, -0.155), (0.145, -0.175), (0.165, -0.21), (0.16, -0.27), (0.135, -0.36), (0.1, -0.45), (0.055, -0.54), (0.02, -0.59), (0, -0.6)], color))

        let text = MeshResource.generateText(name, extrusionDepth: 0.01, font: .systemFont(ofSize: 0.16, weight: .bold))
        let b = text.bounds
        let label = ModelEntity(mesh: text, materials: [UnlitMaterial(color: .white)])
        label.position = [-b.center.x, 0.34 - b.center.y, 0.02]
        let plate = ModelEntity(mesh: .generateBox(size: [b.extents.x + 0.12, b.extents.y + 0.1, 0.01]), materials: [UnlitMaterial(color: color)])
        plate.position = [0, 0.34, 0]
        sign.addChild(plate)
        sign.addChild(label)

        beam = ModelEntity(mesh: Self.cone(), materials: [Self.beamMaterial(glow)])
        var haze = UnlitMaterial(color: glow)
        haze.blending = .transparent(opacity: 0.35)
        let halo = ModelEntity(mesh: .generateSphere(radius: 0.15), materials: [haze])
        dot.addChild(ModelEntity(mesh: .generateSphere(radius: 0.06), materials: [UnlitMaterial(color: glow)]))
        dot.addChild(halo)
        RoomModelBuilder.setDrawOrder(halo, 100_000)        // see-through things on top of the walls, always in the same order
        RoomModelBuilder.setDrawOrder(beam, 100_001)
        for part in [head, body, sign] { robot.addChild(part) }
        for part in [robot, beam, dot] { root.addChild(part) }
    }

    func show(_ pose: LivePose, eye: SIMD3<Float>, inside: Bool) {
        // From outside, the room is the size of a table: a bigger robot and name, so you can still read it
        let size: Float = inside && pose.isInside ? 1 : 2.5
        robot.position = pose.eye
        robot.scale = SIMD3(repeating: size)
        // Head and beam point at the dot itself, so the three always agree
        var look = pose.look, reach: Float = 4
        if let spot = pose.looksAt, simd_length(spot - pose.eye) > 0.05 { look = simd_normalize(spot - pose.eye); reach = simd_length(spot - pose.eye) }
        let turn = simd_quatf(angle: atan2(-look.x, -look.z), axis: [0, 1, 0])
        body.orientation = turn                             // the body only turns, so it stays upright
        head.orientation = turn * simd_quatf(angle: asin(max(-1, min(1, look.y))), axis: [1, 0, 0])

        let start = 0.17 * size                             // just in front of the visor
        beam.isEnabled = reach > start + 0.1
        beam.position = pose.eye + look * start
        beam.orientation = head.orientation
        let wide = min(0.05 * reach, 0.5)
        beam.scale = [wide, wide, max(0.01, reach - start)]
        dot.isEnabled = pose.looksAt != nil
        dot.position = pose.looksAt ?? .zero
        dot.scale = SIMD3(repeating: inside ? 1 : 2)

        let toMe = eye - pose.eye
        if simd_length(SIMD2(toMe.x, toMe.z)) > 1e-4 { sign.orientation = simd_quatf(angle: atan2(toMe.x, toMe.z), axis: [0, 1, 0]) }
    }

    // MARK: Shapes (the front is -z, like a camera)

    /// Turns an outline (radius, height; top to bottom) around the y axis, like clay on a wheel
    private static func round(_ outline: [(r: Float, y: Float)], _ color: UIColor) -> ModelEntity {
        let sides = 32
        var points: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = []
        for (i, p) in outline.enumerated() {
            for s in 0...sides {
                let a = Float(s) / Float(sides) * 2 * .pi
                points.append([sin(a) * p.r, p.y, cos(a) * p.r])
                uv.append([Float(s) / Float(sides), 1 - Float(i) / Float(outline.count - 1)])
            }
        }
        var material = UnlitMaterial(color: color)
        if let paint = shading(color) { material.color = .init(tint: .white, texture: .init(paint)) }
        return ModelEntity(mesh: mesh(points, uv, across: sides, down: outline.count - 1), materials: [material])
    }

    /// A rounded patch lying on the front of the head
    private static func visor(width: Float, height: Float, lift: Float) -> MeshResource {
        let n = 20
        var points: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = []
        for j in 0...n {
            let v = Float(j) / Float(n) * 2 - 1
            let half = width * pow(max(0, 1 - pow(abs(v), 3)), 1 / 3)       // a box with very round corners
            for i in 0...n {
                let a = (Float(i) / Float(n) * 2 - 1) * half, up = -v * height
                points.append([sin(a) * cos(up) * 0.155, 0.01 + sin(up) * 0.125, -cos(a) * cos(up) * 0.155] * lift)
                uv.append([0, 0])
            }
        }
        return mesh(points, uv, across: n, down: n, flipped: true)
    }

    /// Point at the origin, 1 m long, opening to 1 m radius at the far end. Scaled to the real length every frame.
    private static func cone() -> MeshResource {
        let sides = 32
        var points: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = []
        for end in 0...1 {
            for s in 0...sides {
                let a = Float(s) / Float(sides) * 2 * .pi, r: Float = end == 0 ? 0.12 : 1
                points.append([cos(a) * r, sin(a) * r, -Float(end)])
                uv.append([0.5, 1 - Float(end)])
            }
        }
        return mesh(points, uv, across: sides, down: 1)
    }

    private static func mesh(_ points: [SIMD3<Float>], _ uv: [SIMD2<Float>], across: Int, down: Int, flipped: Bool = false) -> MeshResource {
        var corners: [UInt32] = []
        for j in 0..<down {
            for i in 0..<across {
                let a = UInt32(j * (across + 1) + i), b = a + 1, c = a + UInt32(across + 1), d = c + 1
                corners += flipped ? [a, b, c, b, d, c] : [a, c, b, b, c, d]
            }
        }
        var d = MeshDescriptor(name: "teammate")
        d.positions = MeshBuffers.Positions(points)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        d.primitives = .triangles(corners)
        return (try? MeshResource.generate(from: [d])) ?? .generateSphere(radius: 0.1)
    }

    // MARK: Paint

    /// Lighter at the top, darker toward the bottom and the back
    private static func shading(_ color: UIColor) -> TextureResource? {
        picture(CGSize(width: 64, height: 64)) { ctx, size in
            for y in 0..<Int(size.height) {
                for x in 0..<Int(size.width) {
                    let down = CGFloat(y) / size.height, front = (1 - cos(CGFloat(x) / size.width * 2 * .pi)) / 2
                    let dark = 0.42 * pow(down, 1.3) + 0.12 * (1 - front)
                    let shine = max(0, 0.3 - down) * 0.9
                    mix(mix(color, .black, dark), .white, shine).setFill()
                    ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
    }

    /// Strongest at the visor, fading along the way
    private static func beamMaterial(_ color: UIColor) -> UnlitMaterial {
        var m = UnlitMaterial(color: color)
        let fade = picture(CGSize(width: 4, height: 64)) { ctx, size in
            for y in 0..<Int(size.height) {
                UIColor(white: 0.62 - 0.4 * CGFloat(y) / size.height, alpha: 1).setFill()
                ctx.fill(CGRect(x: 0, y: CGFloat(y), width: size.width, height: 1))
            }
        }
        m.blending = .transparent(opacity: fade.map { .init(scale: 1, texture: .init($0)) } ?? 0.18)
        return m
    }

    private static func picture(_ size: CGSize, _ draw: (CGContext, CGSize) -> Void) -> TextureResource? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { draw($0.cgContext, size) }
        return image.cgImage.flatMap { try? TextureResource.generate(from: $0, options: .init(semantic: .color)) }
    }

    private static func mix(_ a: UIColor, _ b: UIColor, _ k: CGFloat) -> UIColor {
        func parts(_ c: UIColor) -> [CGFloat] {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            c.getRed(&r, green: &g, blue: &b, alpha: &a)
            return [r, g, b]
        }
        let c = zip(parts(a), parts(b)).map { $0 + ($1 - $0) * k }
        return UIColor(red: c[0], green: c[1], blue: c[2], alpha: 1)
    }
}

@MainActor
enum LiveUI {
    /// The name others see, and that goes on your tags. Asked once; Join and Work together both start here.
    static func withName(on screen: UIViewController, _ then: @escaping (String) -> Void) {
        if let name = UserDefaults.standard.string(forKey: TagStore.nameKey) { then(name); return }
        let alert = UIAlertController(title: "What's your name?", message: "The others see it in the room and on the tags you add.", preferredStyle: .alert)
        alert.addTextField { $0.placeholder = "Your name"; $0.autocapitalizationType = .words; $0.textContentType = .givenName }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in
            let typed = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !typed.isEmpty else { return }
            let name = String(typed.prefix(24))
            UserDefaults.standard.set(name, forKey: TagStore.nameKey)
            then(name)
        })
        screen.present(alert, animated: true)
    }

    /// The screen in front, so a question isn't lost behind an open alert or sheet
    static func front(of screen: UIViewController) -> UIViewController {
        var top = screen.view.window?.rootViewController ?? screen
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}

/// Rooms that are live nearby. Pick one, the host lets you in, the room opens.
final class JoinViewController: UITableViewController {
    private let name: String
    private let onRoom: (ScanFolder) -> Void
    private var joining: String?
    private var opened = false

    init(name: String, onRoom: @escaping (ScanFolder) -> Void) {
        self.name = name
        self.onRoom = onRoom
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Join a live room"
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
        look()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if !opened, isBeingDismissed || navigationController?.isBeingDismissed == true { LiveSession.shared.stop() }
    }

    private func look() {
        joining = nil
        let live = LiveSession.shared
        live.look(name: name, rooms: ScanLibrary.root)
        live.onNearby = { [weak self] in self?.tableView.reloadData() }
        live.onEnd = { [weak self] why in
            guard let self else { return }
            let alert = UIAlertController(title: "Not connected", message: why, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in self?.look() })
            self.present(alert, animated: true)
        }
        live.onRoom = { [weak self] folder in
            guard let self else { return }
            self.opened = true
            self.dismiss(animated: true) { [onRoom = self.onRoom] in onRoom(ScanLibrary.current(of: folder)) }
        }
        tableView.reloadData()
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { max(LiveSession.shared.nearby.count, 1) }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        "On the other device: open a room, tap ⋯, then Work together. Both need Wi-Fi turned on, on the same network."
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        var c = UIListContentConfiguration.subtitleCell()
        cell.accessoryView = nil
        let nearby = LiveSession.shared.nearby
        if nearby.indices.contains(indexPath.row) {
            let host = nearby[indexPath.row]
            c.text = host.title
            c.secondaryText = joining == host.name ? "Waiting for \(host.name) to let you in…" : "with \(host.name)"
            c.image = UIImage(systemName: "person.2.fill")
        } else {
            c.text = "Looking for live rooms…"
            c.textProperties.color = .secondaryLabel
        }
        if nearby.isEmpty || joining != nil {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            cell.accessoryView = spinner
        }
        cell.contentConfiguration = c
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let nearby = LiveSession.shared.nearby
        guard joining == nil, nearby.indices.contains(indexPath.row) else { return }
        joining = nearby[indexPath.row].name
        LiveSession.shared.join(nearby[indexPath.row])
        tableView.reloadData()
    }
}
