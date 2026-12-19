/*
Scan-to-Plan addition (EXPERIMENT, not in PRD): Walkthrough Mode.
The same room.json, drawn at life size (scale 1), seen from a person's eye instead of from above.
Not an AR session: the camera is ours. Units are meters, y is up, same frame as the scan, the route and the tags.
*/

import UIKit
import RealityKit
import RoomPlan
import Combine
import simd

final class WalkthroughViewController: UIViewController, UIGestureRecognizerDelegate {

    private let scan: ScanFolder
    private let room: CapturedRoom
    private let arView = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
    private let camera = PerspectiveCamera()
    private let coordLabel = UILabel()
    private let stick = JoystickView()
    private var blockers: [Segment2D] = []      // walls (minus doorways) and object outlines, computed once
    private var roomBlockers: [Segment2D] = []  // the scan only (blockers = these + placed equipment)
    private var equipment: EquipmentEditor?     // same editor + equipment.json as Workspace
    private var measure: MeasureTool?           // same measure tool as Workspace
    private var updateSubscription: Cancellable?
    private var keyframes: KeyframeLookup?      // saved scan photos + where the camera was (nil on older scans)
    private var layout: RoomLayout?
    private let tapMarker = ModelEntity(mesh: .generateSphere(radius: 0.04), materials: [UnlitMaterial(color: .systemRed)])
    private var ghost: Entity?                  // where the scan phone stood for the photo being shown
    private var sceneAnchor: AnchorEntity?
    static let ghostColor = UIColor.systemYellow
    static let walkSpeed: Float = 1.4           // m/s, a normal walking pace

    static let eyeHeight: Float = 1.6          // meters above the floor
    private var floorY: Float = 0
    private var position = SIMD2<Float>(0, 0)  // (x, z) in scan coordinates: the person's spot on the floor
    private var yaw: Float = 0                 // radians, turning left/right (0 = looking toward -z)
    private var pitch: Float = 0               // radians, looking up/down

    init(scan: ScanFolder, room: CapturedRoom) {
        self.scan = scan
        self.room = room
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Walkthrough"
        view.backgroundColor = .black

        arView.renderOptions.insert(.disableGroundingShadows)
        arView.renderOptions.insert(.disableMotionBlur)
        arView.renderOptions.insert(.disableDepthOfField)
        arView.environment.background = .color(UIColor(white: 0.12, alpha: 1))
        arView.frame = view.bounds
        arView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(arView)

        // The room at scale 1: no 0.1 like Workspace, so scene meters = scan meters
        floorY = RoomModelBuilder.floorY(of: room)
        let anchor = AnchorEntity(world: .zero)
        let solid = RoomModelBuilder.buildSolid(from: room)       // solid look, scan frame (not re-centered)
        solid.generateCollisionShapes(recursive: true)            // so a tap can find which surface it hit
        anchor.addChild(solid)
        tapMarker.isEnabled = false
        anchor.addChild(tapMarker)
        sceneAnchor = anchor
        anchor.addChild(camera)
        arView.scene.addAnchor(anchor)
        camera.camera.fieldOfViewInDegrees = 70
        camera.camera.near = 0.05

        // Start where the survey started (a spot the phone really stood in), else the scan origin
        if let first = SurveyLayer.loadOrCreate(scan: scan, room: room)?.readings.first {
            position = SIMD2(first.position.x, first.position.z)
        }
        updateCamera()

        // Collision: walls (doorways cut out) + object outlines, from room.json
        keyframes = KeyframeLookup.load(scanFolder: scan.url)
        if let layout = try? RoomLayout.load(from: scan.url.appendingPathComponent("room.json")) {
            self.layout = layout
            roomBlockers = layout.blockingSegments()
            blockers = roomBlockers
            print("walkthrough: \(blockers.count) blocking segments, doorway widths \(layout.passageWidths)")
        }

        // Equipment: the same placements as Workspace, at life size, blocking the walker like objects do
        let editor = EquipmentEditor(scanFolder: scan.url, layout: layout, floorY: floorY, host: self)
        editor.viewerYaw = { [weak self] in
            guard let self else { return 0 }
            let step = Float.pi / 12                                 // front faces you, snapped to 15 degrees
            return (atan2(-cos(self.yaw), sin(self.yaw)) / step).rounded() * step
        }
        editor.onChange = { [weak self] in self?.updateEquipmentBlockers() }
        editor.attach(to: solid)
        equipment = editor
        updateEquipmentBlockers()
        let tool = MeasureTool(scanFolder: scan.url, floorY: floorY, includeCeiling: true, host: self,
                               extraBoxes: { [weak editor] in editor?.measureBoxes ?? [] })
        tool.attach(to: solid)
        let measureItem = UIBarButtonItem(title: "Measure", primaryAction: UIAction { [weak self] _ in self?.measure?.toggle() })
        tool.onToggle = { [weak self, weak measureItem] on in
            measureItem?.title = on ? "Stop" : "Measure"
            measureItem?.style = on ? .done : .plain
            if on { self?.equipment?.deselect() }
        }
        measure = tool
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(title: "＋ Equipment", primaryAction: UIAction { [weak self] _ in self?.measure?.setOn(false); self?.equipment?.openCatalog() }),
            measureItem,
        ]

        let look = UIPanGestureRecognizer(target: self, action: #selector(lookPan(_:)))
        look.delegate = self
        arView.addGestureRecognizer(look)
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.delegate = self
        arView.addGestureRecognizer(tap)
        setupCoordLabel()
        setupStick()

        // Every frame: move by the stick, with collision
        updateSubscription = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] e in self?.tick(e.deltaTime) }
    }

    /// Puts the camera at the person's eyes and points it where yaw/pitch say
    private func updateCamera() {
        camera.position = SIMD3(position.x, floorY + Self.eyeHeight, position.y)
        camera.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0]) * simd_quatf(angle: pitch, axis: [1, 0, 0])
        coordLabel.text = String(format: "  x %.2f  z %.2f  (scan meters)  ", position.x, position.y)
    }

    private func setupStick() {
        stick.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stick)
        NSLayoutConstraint.activate([
            stick.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            stick.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
            stick.widthAnchor.constraint(equalToConstant: 140), stick.heightAnchor.constraint(equalToConstant: 140)
        ])
    }

    /// The look-around drag ignores touches that start on the stick
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !(touch.view?.isDescendant(of: stick) ?? false)
    }

    /// Stick up = walk forward (the way the camera faces), sideways = strafe. Collision decides where we end up.
    private func tick(_ dt: TimeInterval) {
        let v = stick.value                      // x: right, y: forward, each -1...1
        guard v != .zero else { return }
        let forward = SIMD2<Float>(-sin(yaw), -cos(yaw))     // yaw 0 looks toward -z
        let right = SIMD2<Float>(cos(yaw), -sin(yaw))
        let move = (forward * Float(v.y) + right * Float(v.x)) * Self.walkSpeed * Float(min(dt, 0.1))
        let wasInside = equipment?.footprints.contains { $0.contains(position, margin: RoomLayout.walkerRadius) } ?? false
        position = RoomLayout.walk(from: position, by: move, blockers: blockers)
        if wasInside { updateEquipmentBlockers() }               // once you've stepped out, it blocks again
        updateCamera()
    }

    // MARK: - Tap a spot: see the scan photo that looked at it

    /// Placed machines block walking. If you're standing inside one (it was just placed on you), it doesn't, so you can step out.
    private func updateEquipmentBlockers() {
        guard let equipment else { blockers = roomBlockers; return }
        let solid = equipment.footprints.filter { !$0.contains(position, margin: RoomLayout.walkerRadius) }
        blockers = roomBlockers + solid.flatMap { $0.edges }
    }

    @objc private func handleTap(_ g: UITapGestureRecognizer) {
        let point = g.location(in: arView)
        // Measure first when it's on (the tap is a measuring point), then equipment, then the scan photo lookup
        if let measure, measure.isOn {
            _ = measure.handleTap(ray: arView.ray(through: point).map { ($0.origin, $0.direction) })
            return
        }
        if let equipment, let ray = arView.ray(through: point) {
            var floor: SIMD2<Float>?
            if ray.direction.y < -1e-4 {
                let t = (floorY - ray.origin.y) / ray.direction.y
                let p = ray.origin + ray.direction * t
                floor = SIMD2(p.x, p.z)
            }
            if equipment.handleTap(ray: (ray.origin, ray.direction), floor: floor) {
                tapMarker.isEnabled = false
                return
            }
        }
        guard let hit = arView.hitTest(point).first else { return }
        let p = hit.position                                  // scan meters (the room is not re-centered here)
        tapMarker.position = p
        tapMarker.isEnabled = true
        guard let keyframes else {
            showNote("This scan has no saved photos (it was made before keyframes were recorded).")
            return
        }
        let eye = SIMD3<Float>(position.x, floorY + Self.eyeHeight, position.y)
        guard let match = keyframes.best(for: p, room: layout, viewFrom: eye) else {
            showNote(String(format: "No saved photo shows this spot (x %.2f, z %.2f). The scan camera may never have pointed here.", p.x, p.z))
            return
        }
        guard let image = ScanPhotoViewController.markedImage(scan: scan, match: match) else {
            showNote("Couldn't open \(match.frame.file).")
            return
        }
        showGhost(for: match, target: p, keyframes: keyframes)
        let caption = String(format: "Scan photo %@ · %.1f m from this spot · %.0f s into the scan\nTapped at x %.2f, y %.2f, z %.2f (scan meters). Red ring = the spot. Close this to see the yellow camera where the photo was taken.",
                             (match.frame.file as NSString).lastPathComponent, match.distance, match.frame.t, p.x, p.y, p.z)
        present(ScanPhotoViewController(image: image, caption: caption), animated: true)
    }

    // MARK: - Ghost camera: a yellow phone + view cone where the scan photo was taken, and a line to the spot

    private func showGhost(for match: KeyframeLookup.Match, target: SIMD3<Float>, keyframes: KeyframeLookup) {
        ghost?.removeFromParent()
        let material = UnlitMaterial(color: Self.ghostColor)
        let root = Entity()
        root.name = "GhostCamera"

        // The phone and its view cone, in the photo camera's own frame (x right, y up, looking down -z)
        let cam = Entity()
        cam.transform = Transform(matrix: match.frame.cameraToWorld)
        cam.addChild(ModelEntity(mesh: .generateBox(size: [0.15, 0.075, 0.01]), materials: [material]))   // sensor is landscape
        let f = match.frame, depth: Float = 0.4
        let corners: [SIMD3<Float>] = [[0, 0], [keyframes.imageWidth, 0], [keyframes.imageWidth, keyframes.imageHeight], [0, keyframes.imageHeight]].map { (px: SIMD2<Float>) in
            SIMD3((px.x - f.cx) / f.fx * depth, -(px.y - f.cy) / f.fy * depth, -depth)
        }
        for i in 0..<4 {
            cam.addChild(Self.line(from: .zero, to: corners[i], material))                 // cone edges
            cam.addChild(Self.line(from: corners[i], to: corners[(i + 1) % 4], material))  // far rectangle = the photo's frame
        }
        root.addChild(cam)
        // A thin line from the phone to the tapped spot (world coordinates)
        root.addChild(Self.line(from: f.cameraPosition, to: target, material, thickness: 0.006))
        sceneAnchor?.addChild(root)
        ghost = root
    }

    /// A thin box from a to b (in the parent's coordinates)
    private static func line(from a: SIMD3<Float>, to b: SIMD3<Float>, _ material: RealityKit.Material, thickness: Float = 0.01) -> ModelEntity {
        let d = b - a
        let len = simd_length(d)
        let e = ModelEntity(mesh: .generateBox(size: [thickness, thickness, max(len, 0.001)]), materials: [material])
        e.position = (a + b) / 2
        if len > 1e-5 { e.orientation = simd_quatf(from: [0, 0, 1], to: d / len) }
        return e
    }

    private func showNote(_ text: String) {
        let a = UIAlertController(title: nil, message: text, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default))
        present(a, animated: true)
    }

    /// Drag to look around: sideways turns, up/down tilts (clamped so you can't flip over)
    @objc private func lookPan(_ g: UIPanGestureRecognizer) {
        let d = g.translation(in: arView)
        g.setTranslation(.zero, in: arView)
        let radiansPerPoint: Float = 0.005
        yaw -= Float(d.x) * radiansPerPoint
        pitch = max(-1.2, min(1.2, pitch - Float(d.y) * radiansPerPoint))
        updateCamera()
    }

    private func setupCoordLabel() {
        coordLabel.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        coordLabel.textColor = .white
        coordLabel.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        coordLabel.layer.cornerRadius = 8
        coordLabel.clipsToBounds = true
        coordLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(coordLabel)
        NSLayoutConstraint.activate([
            coordLabel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            coordLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12)
        ])
        updateCamera()
    }
}

/// A simple on-screen thumb stick. `value` is -1...1 on each axis; y is up = forward.
final class JoystickView: UIView {
    private let knob = UIView()
    private(set) var value = CGPoint.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.white.withAlphaComponent(0.15)
        layer.cornerRadius = 70
        knob.backgroundColor = UIColor.white.withAlphaComponent(0.6)
        knob.frame = CGRect(x: 0, y: 0, width: 56, height: 56)
        knob.layer.cornerRadius = 28
        knob.isUserInteractionEnabled = false
        addSubview(knob)
        addGestureRecognizer({ let p = UIPanGestureRecognizer(target: self, action: #selector(pan(_:))); p.maximumNumberOfTouches = 1; return p }())
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if value == .zero { knob.center = CGPoint(x: bounds.midX, y: bounds.midY) }
    }

    @objc private func pan(_ g: UIPanGestureRecognizer) {
        let radius = bounds.width / 2 - 28
        let t = g.location(in: self)
        var d = CGPoint(x: t.x - bounds.midX, y: t.y - bounds.midY)
        let len = hypot(d.x, d.y)
        if len > radius { d = CGPoint(x: d.x / len * radius, y: d.y / len * radius) }
        if g.state == .ended || g.state == .cancelled || g.state == .failed {
            value = .zero
            knob.center = CGPoint(x: bounds.midX, y: bounds.midY)
        } else {
            value = CGPoint(x: d.x / radius, y: -d.y / radius)
            knob.center = CGPoint(x: bounds.midX + d.x, y: bounds.midY + d.y)
        }
    }
}

/// Shows one saved scan photo, turned upright, with a ring on the tapped spot
final class ScanPhotoViewController: UIViewController {
    private let image: UIImage
    private let caption: String

    init(image: UIImage, caption: String) {
        self.image = image; self.caption = caption
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        // The photo is 1440 x 1920 px: without this, its natural size pushes the caption and the Close
        // button off the bottom of the screen (that was the "Close doesn't work" bug). Let the photo shrink.
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        imageView.setContentHuggingPriority(.defaultLow, for: .vertical)
        let label = UILabel()
        label.text = caption
        label.numberOfLines = 0
        label.font = .systemFont(ofSize: 13)
        label.textColor = .white
        let close = UIButton(type: .system)
        close.setTitle("Close", for: .normal)
        close.titleLabel?.font = .systemFont(ofSize: 18, weight: .semibold)
        close.setContentCompressionResistancePriority(.required, for: .vertical)
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        close.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [imageView, label, close])
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12)
        ])
    }

    /// The photo with a red ring at the matched pixel, turned so the room's "up" is up.
    /// The camera saves photos in the sensor's sideways orientation; which way to turn depends on how
    /// the phone was held, which the saved camera pose tells us (which camera axis pointed at the ceiling).
    static func markedImage(scan: ScanFolder, match: KeyframeLookup.Match) -> UIImage? {
        let url = scan.url.appendingPathComponent(match.frame.file)
        guard let raw = UIImage(contentsOfFile: url.path)?.cgImage else { return nil }
        let size = CGSize(width: raw.width, height: raw.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let marked = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIImage(cgImage: raw).draw(in: CGRect(origin: .zero, size: size))
            let u = CGFloat(match.pixel.x), v = CGFloat(match.pixel.y), r = size.width * 0.03
            UIColor.systemRed.setStroke()
            let ring = UIBezierPath(ovalIn: CGRect(x: u - r, y: v - r, width: 2 * r, height: 2 * r))
            ring.lineWidth = max(6, r * 0.25)
            ring.stroke()
        }
        guard let cg = marked.cgImage else { return nil }
        let m = match.frame.cameraToWorld
        let camX = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)   // image right
        let camY = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)   // image up
        let orientation: UIImage.Orientation
        if abs(camX.y) > abs(camY.y) {
            orientation = camX.y < 0 ? .right : .left     // phone held upright (portrait)
        } else {
            orientation = camY.y > 0 ? .up : .down         // phone held sideways (landscape)
        }
        return UIImage(cgImage: cg, scale: 1, orientation: orientation)
    }
}
