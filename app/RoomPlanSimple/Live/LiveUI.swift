/*
Scan-to-Plan addition.

Live workspace, what you see of it: your teammates in the room (LivePeople), the Join screen, asking for your name.
The connection is LiveSession.swift, what gets sent is LiveShare.swift.
*/

import RealityKit
import SwiftUI
import UIKit
import simd

extension Notification.Name {
    /// The Workspace saved what someone else changed. Walkthrough, on top of it, draws it again. `object`: what changed, nil = everything.
    static let livePlanChanged = Notification.Name("livePlanChanged")
}

/// The other people, drawn in the room: a small floating robot where their eyes are, a faint beam the way they look,
/// and a glowing dot on the thing they look at.
/// Lives in the room's own frame, so it's right at any model size, also inside the room (Walkthrough).
@MainActor
final class LivePeople {
    static let layerName = "LivePeople"
    private let layer = Entity()
    private var figures: [String: LiveFigure] = [:]
    private let surfaces: MeasureSurfaces?
    private let floorY: Float

    init(floorY: Float, room: URL) {
        surfaces = try? MeasureSurfaces.load(from: room, floorY: floorY)
        self.floorY = floorY
        layer.name = Self.layerName
    }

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
            figure.marks.removeFromParent()
            figures[peer] = nil
        }
        for (peer, person) in people {
            guard let pose = person.track.pose(now: now) else { continue }
            let figure = figures[peer] ?? LiveFigure(person.name, TeamColor.of(person.name, LiveSession.shared.colors) ?? .systemGray)
            if figures[peer] == nil {
                figures[peer] = figure
                layer.addChild(figure.root)
                layer.addChild(figure.marks)
            }
            figure.show(person.mark, floorY: floorY)
            figure.show(pose, eye: eye, inside: inside)
        }
    }
}

/// One teammate: round head with a dark visor, a body that tapers to a point and floats just below it.
/// Lit materials crashed on the big scan (see RoomModelBuilder), so the round shading is painted on.
@MainActor
final class LiveFigure {
    let root = Entity()
    let marks = Entity()                    // what they measure or draw right now
    private let robot = Entity(), head = Entity(), body = Entity(), dot = Entity()
    private var sign = Entity()
    private var shown: LiveMark?
    private let name: String, color: UIColor
    private let beam: ModelEntity

    init(_ name: String, _ color: UIColor) {
        self.name = name
        self.color = color
        let glow = Self.mix(color, .white, 0.45)
        // The same shape as the crew (PebbleShape), about half as big. The visor is where they look from
        head.addChild(Self.round(Self.small(PebbleShape.helmet, up: -Self.visorY), .white))
        head.addChild(ModelEntity(mesh: Self.visor(width: 1.12, height: 0.126, corners: 3.6, lift: 1.03), materials: [UnlitMaterial(color: UIColor(white: 0.06, alpha: 1))]))
        head.addChild(ModelEntity(mesh: Self.visor(width: 0.62, height: 0.034, corners: 3, lift: 1.06), materials: [UnlitMaterial(color: glow)]))
        let neck = -PersonFigure.helmetY - Self.visorY
        body.addChild(Self.round(Self.small(PebbleShape.cup, up: neck), color))
        let rim = Self.round(Self.small(PebbleShape.rim, up: neck), glow)
        rim.model?.materials = [UnlitMaterial(color: glow)]
        body.addChild(rim)

        beam = ModelEntity(mesh: Self.cone(), materials: [Self.beamMaterial(glow)])
        var haze = UnlitMaterial(color: glow)
        haze.blending = .transparent(opacity: 0.35)
        let halo = ModelEntity(mesh: .generateSphere(radius: 0.15), materials: [haze])
        dot.addChild(ModelEntity(mesh: .generateSphere(radius: 0.06), materials: [UnlitMaterial(color: glow)]))
        dot.addChild(halo)
        RoomModelBuilder.setDrawOrder(halo, 100_000)        // see-through things on top of the walls, always in the same order
        RoomModelBuilder.setDrawOrder(beam, 100_001)
        for part in [head, body] { robot.addChild(part) }
        for part in [robot, beam, dot] { root.addChild(part) }
    }

    /// What they're busy with: under their name, and in the room, in their color
    func show(_ mark: LiveMark, floorY: Float) {
        guard mark != shown else { return }
        if shown == nil || mark.doing != shown?.doing {
            sign.removeFromParent()
            sign = TagLayer.sign(name, mark.doing ?? "", color)
            sign.scale = [0.75, 0.75, 0.75]
            sign.position = [0, mark.doing == nil ? 0.3 : 0.36, 0]
            robot.addChild(sign)
        }
        if mark.measure != shown?.measure || mark.draw != shown?.draw {
            for old in Array(marks.children) { old.removeFromParent() }
            for p in mark.measure.prefix(2) {
                let ball = ModelEntity(mesh: .generateSphere(radius: 0.07), materials: [UnlitMaterial(color: color)])
                ball.position = p
                marks.addChild(ball)
            }
            if mark.measure.count >= 2 {
                let a = mark.measure[0], b = mark.measure[1]
                marks.addChild(EquipmentModels.bar(a, b, thick: [0.03, 0.03], color))
                let label = TagLayer.sign(String(format: "%.2f m", simd_length(b - a)), name, color)
                label.position = (a + b) / 2 + [0, 0.3, 0]
                marks.addChild(label)
            }
            if mark.draw.count >= 2, let line = RouteLayer.tube(mark.draw.map { [$0.x, floorY + 0.1, $0.y] }, radius: 0.04) {
                marks.addChild(ModelEntity(mesh: line, materials: [RouteLayer.material(color)]))
            }
        }
        shown = mark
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
        for label in marks.children where label.name == TagLayer.labelName {
            let to = eye - label.position
            label.orientation = simd_quatf(angle: atan2(to.x, to.z), axis: [0, 1, 0])
        }
    }

    // MARK: Shapes (the front is -z, like a camera)

    private static let size: Float = 0.475, visorY: Float = -0.03
    private static func small(_ outline: PebbleShape.Outline, up: Float) -> PebbleShape.Outline { outline.map { (r: $0.r * size, y: ($0.y + up) * size) } }

    /// Turns an outline (radius, height; top to bottom) around the y axis, like clay on a wheel
    private static func round(_ outline: [(r: Float, y: Float)], _ color: UIColor) -> ModelEntity {
        let sides = 32, top = outline.map(\.y).max() ?? 0, tall = max(top - (outline.map(\.y).min() ?? 0), 1e-6)     // painted by height
        var points: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = []
        for p in outline {
            for s in 0...sides {
                let a = Float(s) / Float(sides) * 2 * .pi
                points.append([sin(a) * p.r, p.y, cos(a) * p.r])
                uv.append([Float(s) / Float(sides), 1 - (top - p.y) / tall])
            }
        }
        var material = UnlitMaterial(color: color)
        if let paint = shading(color) { material.color = .init(tint: .white, texture: .init(paint)) }
        return ModelEntity(mesh: mesh(points, uv, across: sides, down: outline.count - 1), materials: [material])
    }

    /// A rounded patch lying on the front of the helmet
    private static func visor(width: Float, height: Float, corners: Float, lift: Float) -> MeshResource {
        let n = 24
        let points = PebbleShape.patch(on: PebbleShape.helmet, y: visorY, wide: width, tall: height, corners: corners, out: lift, n: n).map { SIMD3($0.z, $0.y - visorY, -$0.x) * size }
        return mesh(points, points.map { _ in [0, 0] }, across: n, down: n, flipped: true)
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
    /// What you're busy with, for the others to see
    static var mark = LiveMark() { didSet { if mark != oldValue { LiveSession.shared.send(mark) } } }

    // MARK: Who did what

    /// Writes it down in the room's history. Someone else did it: also a short message at the top of the screen.
    static func did(_ lines: [String], by who: String, in scan: ScanFolder, colors: [String: Int]) {
        guard !lines.isEmpty, who != "me" else { return }
        var team = Team.load(near: scan.url)
        for line in lines { team.log(who, line) }
        team.save(to: scan.url)
        if who != LiveSession.shared.myName { toast(who, lines.last!, TeamColor.of(who, colors) ?? .systemGray) }
    }

    /// You changed equipment: the others get it. Workspace and Walkthrough both end up here.
    static func shareEquipment(_ old: [EquipmentPlacement], _ new: [EquipmentPlacement], in scan: ScanFolder) {
        let change = ListChanges.between(old, new)
        guard !change.isEmpty, LiveSession.shared.isLive(in: scan.name) else { return }
        LiveSession.shared.send(.equipment(change))
        did(LiveWords.equipment(old, new), by: LiveSession.shared.myName, in: scan, colors: LiveSession.shared.colors)
    }

    private static weak var lastToast: UIView?

    static func toast(_ who: String, _ what: String, _ color: UIColor) {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        lastToast?.removeFromSuperview()
        let text = NSMutableAttributedString(string: who, attributes: [.font: UIFont.preferredFont(forTextStyle: .subheadline).withWeight(.bold)])
        text.append(NSAttributedString(string: " " + what, attributes: [.font: UIFont.preferredFont(forTextStyle: .subheadline)]))
        let label = UILabel()
        label.attributedText = text
        label.textColor = .white
        label.numberOfLines = 2
        label.translatesAutoresizingMaskIntoConstraints = false
        let box = UIView()
        box.backgroundColor = color.withAlphaComponent(0.95)
        box.layer.cornerRadius = 14
        box.layer.borderWidth = 1
        box.layer.borderColor = UIColor.white.withAlphaComponent(0.6).cgColor
        box.isUserInteractionEnabled = false                 // never in the way of a tap
        box.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(label)
        window.addSubview(box)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: box.topAnchor, constant: 8), label.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -8),
            label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 14), label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -14),
            box.centerXAnchor.constraint(equalTo: window.centerXAnchor),
            box.widthAnchor.constraint(lessThanOrEqualTo: window.widthAnchor, constant: -32),
            box.topAnchor.constraint(equalTo: window.safeAreaLayoutGuide.topAnchor, constant: 150),       // under the title and the labels
        ])
        lastToast = box
        UIAccessibility.post(notification: .announcement, argument: text.string)
        UIView.animate(withDuration: 0.4, delay: 3.5, options: .allowUserInteraction) { box.alpha = 0 } completion: { _ in box.removeFromSuperview() }
    }

    static func showActivity(_ scan: ScanFolder, on screen: UIViewController) {
        let list = UIHostingController(rootView: ActivityList(team: Team.load(near: scan.url)) { [weak screen] in screen?.dismiss(animated: true) })
        list.sheetPresentationController?.detents = [.medium(), .large()]
        screen.present(list, animated: true)
    }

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
            c.secondaryText = joining == host.name ? (LiveSession.shared.joinCode.map { "Your code: \($0)\nTell it to \(host.name), who has to let you in." } ?? "Calling \(host.name)…") : "with \(host.name)"
            c.image = UIImage(systemName: "person.2.fill")
            c.secondaryTextProperties.numberOfLines = 0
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
