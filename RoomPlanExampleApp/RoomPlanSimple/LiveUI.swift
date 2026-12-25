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

/// The other people, drawn in the room: a ball where their eyes are, their name, and a ring on the floor where they're looking.
/// Lives in the room's own frame, so it's right at any model size, also inside the room (Walkthrough).
@MainActor
final class LivePeople {
    static let layerName = "LivePeople"
    private static let colors: [UIColor] = [.systemPink, .systemBlue, .systemPurple, .systemIndigo, .magenta, .black]     // nothing the heat map, furniture or tags use
    private let layer = Entity()
    private var figures: [String: (body: Entity, spot: Entity)] = [:]
    private let floorY: Float

    init(floorY: Float) {
        self.floorY = floorY
        layer.name = Self.layerName
    }

    /// The same color on every device: it comes from the name
    static func color(_ name: String) -> UIColor { colors[name.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) % 9973 } % colors.count] }

    /// Every frame. `eye`: your own eyes in the room's frame, for turning the names to you. `inside`: you're in Walkthrough.
    func update(in room: Entity, eye: SIMD3<Float>, inside: Bool) {
        if layer.parent !== room { room.addChild(layer) }
        // Quiet for a while (app in the background, bad connection): better not shown than shown in the wrong place
        let people = LiveSession.shared.people.filter { $0.value.pose != nil && Date().timeIntervalSince($0.value.seen) < 5 }
        for (peer, figure) in figures where people[peer] == nil {
            figure.body.removeFromParent()
            figure.spot.removeFromParent()
            figures[peer] = nil
        }
        for (peer, person) in people {
            guard let pose = person.pose else { continue }
            let isNew = figures[peer] == nil
            let figure = figures[peer] ?? make(person.name)
            figures[peer] = figure
            // Positions come 10 times a second: glide to the newest one instead of jumping
            let step: Float = isNew ? 1 : 0.2
            figure.body.position += (pose.eye - figure.body.position) * step
            // From outside, the room is the size of a table: a bigger ball and name, so you can still read it
            figure.body.scale = SIMD3(repeating: inside && pose.isInside ? 1 : 2.5)
            figure.spot.scale = SIMD3(repeating: inside ? 1 : 1.6)
            if let spot = pose.looksAt {
                figure.spot.position += (SIMD3(spot.x, floorY + 0.06, spot.z) - figure.spot.position) * step
            }
            figure.spot.isEnabled = pose.looksAt != nil
            let toMe = eye - figure.body.position
            if simd_length(SIMD2(toMe.x, toMe.z)) > 1e-4 { figure.body.orientation = simd_quatf(angle: atan2(toMe.x, toMe.z), axis: [0, 1, 0]) }
        }
    }

    private func make(_ name: String) -> (body: Entity, spot: Entity) {
        let material = UnlitMaterial(color: Self.color(name))
        let body = Entity()
        body.addChild(ModelEntity(mesh: .generateSphere(radius: 0.14), materials: [material]))
        let text = MeshResource.generateText(name, extrusionDepth: 0.01, font: .systemFont(ofSize: 0.18, weight: .bold))
        let b = text.bounds
        let label = ModelEntity(mesh: text, materials: [UnlitMaterial(color: .white)])
        label.position = [-b.center.x, 0.32 - b.center.y, 0.02]
        let plate = ModelEntity(mesh: .generateBox(size: [b.extents.x + 0.12, b.extents.y + 0.1, 0.01]), materials: [material])
        plate.position = [0, 0.32, 0]
        body.addChild(plate)
        body.addChild(label)
        let spot = ModelEntity(mesh: .generateBox(size: [0.5, 0.02, 0.5], cornerRadius: 0.01), materials: [material])
        let hole = ModelEntity(mesh: .generateBox(size: [0.34, 0.024, 0.34]), materials: [UnlitMaterial(color: .white)])
        spot.addChild(hole)
        layer.addChild(body)
        layer.addChild(spot)
        return (body, spot)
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
