/*
Scan-to-Plan addition: the equipment screens and the ONE editor used by both Workspace (AR, table size or life size)
and Walkthrough. Each view only hands the editor two things: the room's content entity (scan frame) and, for each
tap, a ray in that same frame. Everything else (catalog, placing, moving, turning, poses, delete, fit card, saving to
equipment.json) lives here, so the views can't drift apart.
*/

import UIKit
import RealityKit
import Combine
import simd

// MARK: - 3D preview (catalog detail)

/// A small non-AR view that shows one equipment model on a grid, turning slowly. Drag to turn it yourself.
final class EquipmentPreviewView: UIView {
    private let arView = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
    private let anchor = AnchorEntity(world: .zero)
    private let turntable = Entity()
    private let camera = PerspectiveCamera()
    private var spin: Cancellable?
    private var autoSpin = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        arView.renderOptions.insert(.disableGroundingShadows)
        arView.renderOptions.insert(.disableMotionBlur)
        arView.renderOptions.insert(.disableDepthOfField)
        arView.environment.background = .color(UIColor(white: 0.93, alpha: 1))
        arView.frame = bounds
        arView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(arView)
        anchor.addChild(turntable)
        anchor.addChild(camera)
        arView.scene.addAnchor(anchor)
        camera.camera.fieldOfViewInDegrees = 40
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pan(_:))))
        spin = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] e in
            guard let self, self.autoSpin else { return }
            self.turntable.orientation = simd_quatf(angle: Float(e.deltaTime) * 0.35, axis: [0, 1, 0]) * self.turntable.orientation
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ spec: EquipmentSpec, _ c: EquipmentConfiguration) {
        turntable.children.removeAll()
        let model = EquipmentModels.make(spec, c)
        model.position.x = -(c.minX + c.maxX) / 2            // turn around the middle of the footprint
        turntable.addChild(model)
        // 1 m grid under it, for scale
        let size = max(c.length, c.width, 2) + 1
        let n = Int(ceil(size))
        for i in -n...n {
            let f = Float(i)
            for (a, b) in [(SIMD3(f, 0.001, Float(-n)), SIMD3(f, 0.001, Float(n))), (SIMD3(Float(-n), 0.001, f), SIMD3(Float(n), 0.001, f))] {
                turntable.addChild(EquipmentModels.bar(a, b, thick: [0.002, 0.01], UIColor(white: 0.75, alpha: 1)))
            }
        }
        let reach = max(c.length, c.height, c.width)
        camera.look(at: [0, c.height * 0.4, 0], from: [reach * 1.1, c.height * 0.4 + reach * 0.75, reach * 1.6], relativeTo: nil)
    }

    @objc private func pan(_ g: UIPanGestureRecognizer) {
        autoSpin = false
        let dx = Float(g.translation(in: self).x)
        g.setTranslation(.zero, in: self)
        turntable.orientation = simd_quatf(angle: dx * 0.01, axis: [0, 1, 0]) * turntable.orientation
    }
}

// MARK: - Catalog list

final class EquipmentCatalogViewController: UITableViewController {
    private let onAdd: ((EquipmentSpec) -> Void)?

    init(onAdd: ((EquipmentSpec) -> Void)?) {
        self.onAdd = onAdd
        super.init(style: .insetGrouped)
        title = "Equipment"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { EquipmentCatalog.all.count }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        "Simple shapes in the real published sizes. Tap one to see it in 3D and add it."
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let spec = EquipmentCatalog.all[indexPath.row]
        let c = spec.configurations[0]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        var content = cell.defaultContentConfiguration()
        content.text = spec.name
        content.textProperties.font = .preferredFont(forTextStyle: .headline)
        content.secondaryText = spec.category + "\n" + String(format: "%.2f m wide, %.2f m high, %.2f m long", c.width, c.height, c.length)
        content.secondaryTextProperties.numberOfLines = 0
        content.image = UIImage(systemName: spec.id.hasPrefix("genie") ? "arrow.up.and.down.square" : "hammer")
        content.imageProperties.tintColor = spec.id.hasPrefix("genie") ? UIColor(red: 0.10, green: 0.42, blue: 0.78, alpha: 1) : .darkGray
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let spec = EquipmentCatalog.all[indexPath.row]
        navigationController?.pushViewController(EquipmentDetailViewController(spec: spec, onAdd: onAdd.map { add in
            { [weak self] in self?.dismiss(animated: true) { add(spec) } }
        }), animated: true)
    }
}

// MARK: - Detail: 3D preview, poses, verified vs estimated, sources

final class EquipmentDetailViewController: UIViewController {
    private let spec: EquipmentSpec
    private let here: String?
    private let onAdd: (() -> Void)?
    private let preview = EquipmentPreviewView()
    private let poses: UISegmentedControl
    private let text = UITextView()
    private var configuration: EquipmentConfiguration

    /// `here`: about this one in this room (nil = from the catalog)
    init(spec: EquipmentSpec, configurationId: String? = nil, here: String? = nil, onAdd: (() -> Void)?) {
        self.spec = spec
        self.here = here
        self.onAdd = onAdd
        self.configuration = spec.configuration(configurationId ?? spec.configurations[0].id)
        poses = UISegmentedControl(items: spec.configurations.map { String($0.name.prefix { $0 != "(" }).trimmingCharacters(in: .whitespaces) })      // all of it is written under it
        super.init(nibName: nil, bundle: nil)
        title = spec.name
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        if onAdd != nil {
            navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Add to room", primaryAction: UIAction { [weak self] _ in self?.onAdd?() })
        }
        poses.selectedSegmentIndex = spec.configurations.firstIndex { $0.id == configuration.id } ?? 0
        poses.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.configuration = self.spec.configurations[self.poses.selectedSegmentIndex]
            self.refresh()
        }, for: .valueChanged)
        text.isEditable = false
        text.font = .preferredFont(forTextStyle: .footnote)
        text.dataDetectorTypes = .link
        for v in [preview, poses, text] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            preview.topAnchor.constraint(equalTo: g.topAnchor),
            preview.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            preview.heightAnchor.constraint(equalTo: view.heightAnchor, multiplier: 0.36),
            poses.topAnchor.constraint(equalTo: preview.bottomAnchor, constant: 8),
            poses.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 12),
            poses.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -12),
            text.topAnchor.constraint(equalTo: poses.bottomAnchor, constant: 4),
            text.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 8),
            text.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -8),
            text.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        refresh()
    }

    private func refresh() {
        preview.show(spec, configuration)
        text.text = (here.map { "IN THIS ROOM\n\($0)\n\n" } ?? "") + Self.describe(spec, configuration)
    }

    static func describe(_ spec: EquipmentSpec, _ c: EquipmentConfiguration) -> String {
        var s = "\(spec.manufacturer) \(spec.model) · \(spec.category)\n\(spec.summary)\n\n"
        s += String(format: "THIS POSE (%@): %.2f L × %.2f W × %.2f H m\n%@\n\n", c.name, c.length, c.width, c.height, c.note)
        s += "VERIFIED (published)\n" + spec.verified.map { String(format: "• %@: %.3f m", $0.name, $0.meters) }.joined(separator: "\n")
        s += "\n\nESTIMATED (not published; shape only)\n" + spec.estimated.map { "• \($0.name): \(fmt($0.meters)) (\($0.source.replacingOccurrences(of: "estimated: ", with: "")))" }.joined(separator: "\n")
        s += "\n\nLIMITATIONS\n" + spec.limitations.map { "• \($0)" }.joined(separator: "\n")
        s += "\n\nSOURCES\n" + spec.sources.map { "• \($0)" }.joined(separator: "\n")
        s += "\n\nMODEL\n\(spec.assetOrigin)\nGrid squares are 1 m. Visual aid only: not a clearance, load or safety check."
        return s
    }

    private static func fmt(_ v: Float) -> String { v == v.rounded() && v > 2 ? String(Int(v)) : String(format: "%.2f m", v) }
}

// MARK: - The shared editor

final class EquipmentEditor {
    enum Mode { case idle, placing(EquipmentSpec), moving }

    private(set) var items: [EquipmentPlacement]
    /// A finished plan: tapping a machine still shows its size and fit, but nothing about it can change
    var isClosed = false { didSet { for b in editButtons { b.isHidden = isClosed } } }
    private var editButtons: [UIButton] = []
    private(set) var selectedId: String?
    private(set) var mode = Mode.idle { didSet { onModeChange?() } }
    /// Called when it starts or stops waiting for a tap on the floor (Workspace shows that with a Cancel button)
    var onModeChange: (() -> Void)?
    var isWaitingForTap: Bool { if case .idle = mode { return false } else { return true } }
    var isVisible = true { didSet { rebuild() } }
    /// Called after anything changes (Walkthrough rebuilds its collision; Workspace saves the layer state)
    var onChange: (() -> Void)?
    /// Called after you changed something (not when someone else did), with the list before and after
    var onShare: ((_ old: [EquipmentPlacement], _ new: [EquipmentPlacement]) -> Void)?
    /// Everyone's color, for the name signs
    var team: [String: Int] = [:] { didSet { if team != oldValue { rebuild() } } }
    var selectedName: String? { items.first { $0.id == selectedId }?.name }
    /// How the view turns "face me" into a yaw (scan frame): used when placing so the machine faces the viewer
    var viewerYaw: (() -> Float)?

    private let scanFolder: URL
    private let layout: RoomLayout?
    private let floorY: Float
    private weak var host: UIViewController?
    private weak var content: Entity?

    /// "Can it get in?" (EquipmentTripPlayer.swift). Only Workspace sets it: Walkthrough has no room for it
    var onTrip: ((EquipmentPlacement) -> Void)? { didSet { tripButton.isHidden = onTrip == nil } }
    private lazy var tripButton: UIButton = {
        var c = UIButton.Configuration.filled()
        c.title = "Can it get in?"
        c.image = UIImage(systemName: "door.left.hand.open")
        c.imagePadding = 8
        c.baseForegroundColor = .white
        c.baseBackgroundColor = RouteLayer.routeColor
        c.background.cornerRadius = 10
        let b = UIButton(configuration: c, primaryAction: UIAction { [weak self] _ in
            guard let self, let i = self.index(of: self.selectedId) else { return }
            self.onTrip?(self.items[i])
        })
        b.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return b
    }()

    // UI (added to the host's view)
    private let card = UILabel(), titleLabel = UILabel()
    private let titleRow = UIStackView()
    private let cardBox = UIView()
    var isCardShown: Bool { !cardBox.isHidden }
    private let bar = UIStackView()

    /// `cardStack`: where the card goes (Workspace's bottom stack). nil = pinned to the bottom of the screen (Walkthrough).
    init(scanFolder: URL, layout: RoomLayout?, floorY: Float, host: UIViewController, cardStack: UIStackView? = nil) {
        self.scanFolder = scanFolder
        self.layout = layout
        self.floorY = floorY
        self.host = host
        self.items = EquipmentStore.load(scanFolder: scanFolder)
        setupUI(in: host.view, cardStack: cardStack)
    }

    /// Put (or move) the equipment layer under this room content. Call again when the view rebuilds its room.
    func attach(to content: Entity) {
        self.content = content
        rebuild()
    }

    /// Reads equipment.json again (the other view may have changed it)
    func reload() {
        guard !isClosed else { return }
        items = EquipmentStore.load(scanFolder: scanFolder)
        deselect()
        onChange?()
    }

    /// Someone else changed the equipment. Starts from the file: the other screen may have saved since.
    func take(_ change: ListChanges<EquipmentPlacement>) -> (old: [EquipmentPlacement], new: [EquipmentPlacement]) {
        let old = EquipmentStore.load(scanFolder: scanFolder), new = change.applied(to: old)
        guard !isClosed, new != old else { return (old, old) }
        do { try EquipmentStore.save(new, scanFolder: scanFolder) }
        catch { print("⚠️ Could not save equipment.json: \(error)") }
        refresh()
        return (old, new)
    }

    /// Reads the file again without closing what you're doing
    func refresh() {
        items = EquipmentStore.load(scanFolder: scanFolder)
        if selectedId != nil, index(of: selectedId) == nil { deselect() }           // someone removed the one you had selected
        rebuild()
        if selectedId != nil, !isWaitingForTap { refreshCard() }
        onChange?()
    }

    func openCatalog() {
        guard !isClosed else { return }
        let catalog = EquipmentCatalogViewController { [weak self] spec in self?.startPlacing(spec) }
        host?.present(UINavigationController(rootViewController: catalog), animated: true)
    }

    func startPlacing(_ spec: EquipmentSpec) {
        mode = .placing(spec)
        selectedId = nil
        rebuild()
        showCard("Tap the floor to place the \(spec.name).", buttons: false)
    }

    /// Every placed machine as a box, so the measure tool can tap them
    var measureBoxes: [MeasureBox] {
        items.compactMap { p in
            guard let c = p.configuration else { return nil }
            return MeasureBox(transform: p.envelopeTransform(c, floorY: floorY), size: [c.length, c.height, c.width], name: p.spec?.name ?? "equipment")
        }
    }

    /// Footprints of every placed machine (for Walkthrough collision)
    var footprints: [Footprint2D] { items.compactMap { p in p.configuration.map { p.footprint($0) } } }

    // MARK: Taps

    /// `ray` and `floor` are in the scan frame. Returns true if the editor used the tap.
    func handleTap(ray: (origin: SIMD3<Float>, direction: SIMD3<Float>)?, floor: SIMD2<Float>?) -> Bool {
        switch mode {
        case .placing(let spec):
            guard let floor else { showCard("That's not the floor. Tap the floor where the \(spec.name) should stand.", buttons: false); return true }
            var p = EquipmentPlacement.new(spec: spec, at: floor, yaw: 0)
            if let yaw = viewerYaw?() { p.yaw = yaw }
            items.append(p)
            selectedId = p.id
            mode = .idle
            commit()
            return true
        case .moving:
            guard let floor, let i = index(of: selectedId) else { mode = .idle; refreshCard(); return true }
            items[i].x = floor.x; items[i].z = floor.y
            items[i].touch()
            mode = .idle
            commit()
            return true
        case .idle:
            if isVisible, let ray, let id = hit(ray) {
                selectedId = id
                rebuild()
                refreshCard()
                return true
            }
            if selectedId != nil { deselect() }
            return false
        }
    }

    /// The nearest placed machine the ray hits (its overall box)
    func hit(_ ray: (origin: SIMD3<Float>, direction: SIMD3<Float>)) -> String? {
        var best: (Float, String)?
        for p in items {
            guard let c = p.configuration else { continue }
            let m = p.envelopeTransform(c, floorY: floorY)
            if let t = RayMath.hitBox(origin: ray.origin, direction: ray.direction, boxToWorld: m, size: [c.length, c.height, c.width]),
               t < (best?.0 ?? .infinity) { best = (t, p.id) }
        }
        return best?.1
    }

    func deselect() {
        selectedId = nil
        mode = .idle
        rebuild()
        cardBox.isHidden = true
    }

    /// Picks one without a tap. `moving` = the next tap on the floor puts it there
    func select(_ id: String, moving: Bool = false) {
        guard index(of: id) != nil else { return }
        selectedId = id
        rebuild()
        if moving, !isClosed { mode = .moving; showCard("Tap the floor where it should go.", buttons: false) } else { refreshCard() }
    }

    // MARK: Editing

    private func index(of id: String?) -> Int? { items.firstIndex { $0.id == id } }

    private func rotate(by degrees: Float) {
        guard let i = index(of: selectedId) else { return }
        var yaw = items[i].yaw + degrees * .pi / 180
        yaw = atan2(sin(yaw), cos(yaw))
        items[i].yaw = yaw
        items[i].touch()
        commit()
    }

    private func nextPose() {
        guard let i = index(of: selectedId), let spec = items[i].spec else { return }
        let k = spec.configurations.firstIndex { $0.id == items[i].configurationId } ?? 0
        items[i].configurationId = spec.configurations[(k + 1) % spec.configurations.count].id
        items[i].touch()
        commit()
    }

    private func delete() {
        guard let i = index(of: selectedId) else { return }
        items.remove(at: i)
        selectedId = nil
        commit()
        cardBox.isHidden = true
    }

    private func commit() {
        guard !isClosed else { return }
        let old = EquipmentStore.load(scanFolder: scanFolder)
        do { try EquipmentStore.save(items, scanFolder: scanFolder) }
        catch { print("⚠️ Could not save equipment.json: \(error)") }
        rebuild()
        refreshCard()
        onShare?(old, items)
        onChange?()
    }

    private func rebuild() {
        guard let content else { return }
        content.findEntity(named: EquipmentLayer.layerName)?.removeFromParent()
        let layer = EquipmentLayer.make(items, floorY: floorY, room: layout, selectedId: selectedId)
        for p in items {
            guard let who = p.author, let c = p.configuration, let holder = layer.findEntity(named: EquipmentLayer.prefix + p.id) else { continue }
            let sign = TagLayer.sign(p.name, who, TeamColor.of(who, team) ?? UIColor.black.withAlphaComponent(0.75))
            sign.position = [(c.minX + c.maxX) / 2, c.height + 0.35, 0]
            holder.addChild(sign)
        }
        layer.isEnabled = isVisible
        content.addChild(layer)
    }

    // MARK: Card + buttons

    private func refreshCard() {
        guard let i = index(of: selectedId), let spec = items[i].spec else { cardBox.isHidden = true; return }
        var line = ""
        if let layout {
            let issues = EquipmentFit.issues(for: items[i], in: layout, others: items)
            line = issues.isEmpty ? "✓ No overlaps found here" : "⚠︎ " + Array(Set(issues.map { $0.text })).sorted().joined(separator: ", ")
        }
        showCard(line, title: spec.name, buttons: true)
    }

    /// Everything the card leaves out, for the top of the details page
    private func facts(_ p: EquipmentPlacement, _ c: EquipmentConfiguration) -> String {
        var s = String(format: "Pose: %@\nPlace: x %.2f, z %.2f, turned %.0f°", c.name, p.x, p.z, p.yaw * 180 / .pi)
        if let layout {
            let doors = EquipmentFit.doors(for: c, in: layout)
            if !doors.isEmpty { s += "\nDoors and openings big enough for this pose: \(doors.filter { $0.fitsWidth && $0.fitsHeight }.count) of \(doors.count)" }
        }
        if let who = p.author { s += "\nPlaced by \(who)" + (p.changedBy.map { $0 == who ? "" : ", last changed by \($0)" } ?? "") }
        return s
    }

    private func openDetails() {
        guard let i = index(of: selectedId), let spec = items[i].spec, let c = items[i].configuration else { return }
        let detail = EquipmentDetailViewController(spec: spec, configurationId: c.id, here: facts(items[i], c), onAdd: nil)
        detail.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak detail] _ in detail?.dismiss(animated: true) })
        host?.present(UINavigationController(rootViewController: detail), animated: true)
    }

    private func showCard(_ text: String, title: String? = nil, buttons: Bool) {
        titleLabel.text = title
        titleRow.isHidden = title == nil
        card.text = text
        card.isHidden = text.isEmpty
        bar.isHidden = !buttons
        tripButton.isHidden = !buttons || onTrip == nil
        cardBox.isHidden = false
        if let view = host?.view, cardBox.superview === view { view.bringSubviewToFront(cardBox) }
    }

    private func setupUI(in view: UIView, cardStack: UIStackView?) {
        cardBox.backgroundColor = UIColor.black.withAlphaComponent(0.78)
        cardBox.layer.cornerRadius = 12
        cardBox.isHidden = true
        cardBox.translatesAutoresizingMaskIntoConstraints = false
        card.textColor = .white
        card.font = .preferredFont(forTextStyle: .subheadline)
        card.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 0
        var x = UIButton.Configuration.plain()
        x.image = UIImage(systemName: "xmark")
        x.baseForegroundColor = .white
        x.contentInsets = .zero
        let close = UIButton(configuration: x, primaryAction: UIAction { [weak self] _ in self?.deselect() })
        close.accessibilityLabel = "Close"
        close.widthAnchor.constraint(equalToConstant: 44).isActive = true
        close.heightAnchor.constraint(equalToConstant: 44).isActive = true
        close.setContentHuggingPriority(.required, for: .horizontal)
        titleRow.addArrangedSubview(titleLabel)
        titleRow.addArrangedSubview(close)
        titleRow.alignment = .center
        card.numberOfLines = 0
        bar.axis = .horizontal
        bar.distribution = .fillEqually
        bar.spacing = 6
        func button(_ title: String?, _ image: String?, _ name: String, _ action: UIAction?) -> UIButton {
            var config = UIButton.Configuration.filled()
            config.title = title
            config.image = image.flatMap { UIImage(systemName: $0) }
            config.baseBackgroundColor = UIColor.white.withAlphaComponent(0.16)
            config.baseForegroundColor = .white
            config.background.cornerRadius = 10
            config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 2, bottom: 6, trailing: 2)
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = .capped(.subheadline); return a }
            let b = UIButton(configuration: config, primaryAction: action)
            b.accessibilityLabel = name
            b.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            return b
        }
        let left = button(nil, "rotate.left", "Turn left 15 degrees", UIAction { [weak self] _ in self?.rotate(by: 15) })
        let right = button(nil, "rotate.right", "Turn right 15 degrees", UIAction { [weak self] _ in self?.rotate(by: -15) })
        let move = button("Move", nil, "Move", UIAction { [weak self] _ in
            guard let self else { return }
            self.mode = .moving
            self.showCard("Tap the floor where it should go.", buttons: false)
        })
        let more = button("More", nil, "More", nil)
        more.showsMenuAsPrimaryAction = true
        more.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in          // made when it opens: a finished plan only has Details
            var all = [UIAction(title: "Details and sizes", image: UIImage(systemName: "info.circle")) { _ in self?.openDetails() }]
            if self?.isClosed == false {
                all.append(UIAction(title: "Change pose", image: UIImage(systemName: "arrow.triangle.2.circlepath")) { _ in self?.nextPose() })
                all.append(UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in self?.delete() })
            }
            done(all)
        }])
        editButtons = [left, right, move]
        for b in [left, right, move, more] { bar.addArrangedSubview(b) }
        let inner = UIStackView(arrangedSubviews: [titleRow, card, tripButton, bar])      // a hidden arranged view takes no space
        tripButton.isHidden = true
        inner.axis = .vertical
        inner.spacing = 8
        inner.translatesAutoresizingMaskIntoConstraints = false
        cardBox.addSubview(inner)
        if let cardStack { cardStack.addArrangedSubview(cardBox) } else {
            view.addSubview(cardBox)
            let g = view.safeAreaLayoutGuide
            NSLayoutConstraint.activate([
                cardBox.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 10),
                cardBox.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -10),
                cardBox.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -10),
            ])
        }
        NSLayoutConstraint.activate([
            inner.topAnchor.constraint(equalTo: cardBox.topAnchor, constant: 10),
            inner.leadingAnchor.constraint(equalTo: cardBox.leadingAnchor, constant: 10),
            inner.trailingAnchor.constraint(equalTo: cardBox.trailingAnchor, constant: -10),
            inner.bottomAnchor.constraint(equalTo: cardBox.bottomAnchor, constant: -10),
        ])
    }
}
