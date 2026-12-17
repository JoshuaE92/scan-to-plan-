/*
Scan-to-Plan addition (EXPERIMENT, not in PRD): Walkthrough Mode.
The same room.json, drawn at life size (scale 1), seen from a person's eye instead of from above.
Not an AR session: the camera is ours. Units are meters, y is up, same frame as the scan, the route and the tags.
*/

import UIKit
import RealityKit
import RoomPlan
import simd

final class WalkthroughViewController: UIViewController {

    private let scan: ScanFolder
    private let room: CapturedRoom
    private let arView = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
    private let camera = PerspectiveCamera()
    private let coordLabel = UILabel()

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
        arView.environment.background = .color(.black)
        arView.frame = view.bounds
        arView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(arView)

        // The room at scale 1: no 0.1 like Workspace, so scene meters = scan meters
        floorY = RoomModelBuilder.floorY(of: room)
        let anchor = AnchorEntity(world: .zero)
        anchor.addChild(RoomModelBuilder.build(from: room))
        anchor.addChild(camera)
        arView.scene.addAnchor(anchor)
        camera.camera.fieldOfViewInDegrees = 70
        camera.camera.near = 0.05

        // Start where the survey started (a spot the phone really stood in), else the scan origin
        if let first = SurveyLayer.loadOrCreate(scan: scan, room: room)?.readings.first {
            position = SIMD2(first.position.x, first.position.z)
        }
        updateCamera()

        arView.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(lookPan(_:))))
        setupCoordLabel()
    }

    /// Puts the camera at the person's eyes and points it where yaw/pitch say
    private func updateCamera() {
        camera.position = SIMD3(position.x, floorY + Self.eyeHeight, position.y)
        camera.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0]) * simd_quatf(angle: pitch, axis: [1, 0, 0])
        coordLabel.text = String(format: "  x %.2f  z %.2f  (scan meters)  ", position.x, position.y)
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
            coordLabel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12)
        ])
        updateCamera()
    }
}
