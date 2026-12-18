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
    private var updateSubscription: Cancellable?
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
        anchor.addChild(RoomModelBuilder.buildSolid(from: room))   // solid look, scan frame (not re-centered)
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
        if let layout = try? RoomLayout.load(from: scan.url.appendingPathComponent("room.json")) {
            blockers = layout.blockingSegments()
            print("walkthrough: \(blockers.count) blocking segments, doorway widths \(layout.passageWidths)")
        }

        let look = UIPanGestureRecognizer(target: self, action: #selector(lookPan(_:)))
        look.delegate = self
        arView.addGestureRecognizer(look)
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
        position = RoomLayout.walk(from: position, by: move, blockers: blockers)
        updateCamera()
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
