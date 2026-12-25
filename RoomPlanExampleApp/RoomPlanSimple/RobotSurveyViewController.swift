/*
Scan-to-Plan addition.

Shows a real robot's survey (RobotSurvey.swift): the room in 3D, and a replay of the drive.
Press play and the robot drives its real path while the heat map fills in behind it.
"What we missed" marks the floor no reading was close to, and where to send the robot back (RobotGaps.swift).
There, play shows a SIMULATED trip: it shows which floor would get checked, and never makes up a reading.

A screen of its own. It never touches My rooms, their files, or a live room.
The heat map tiles and the path are drawn by the same code the Workspace uses (HeatMapLayer, SurveyLayer).
*/

import ARKit
import Combine
import RealityKit
import UIKit
import simd

final class RobotSurveyViewController: UIViewController {

    private let survey: RobotSurvey
    private static let hasAR = ARWorldTrackingConfiguration.isSupported      // false on the Mac: turn the model with the mouse
    private lazy var arView = ARView(frame: .zero, cameraMode: Self.hasAR ? .ar : .nonAR, automaticallyConfigureSession: false)
    private var started = false
    private var anchor: AnchorEntity?
    private let content = Entity()                       // the room, in the survey's own coordinates
    private let robot = Entity()
    private var heat: Entity?
    private var trail: Entity?
    private var updates: Cancellable?
    private static let wallsDrawn: Float = 1.2           // meters: low, so you can look in (the map has no heights anyway)

    // Replay
    private static let speed = 12.0                      // times faster than real life: 6.7 minutes becomes about 34 seconds
    private var time = 0.0
    private var isPlaying = false
    private var drawnCount = 0                           // how many readings the heat map on screen was made from
    private var isBuilding = false

    // What we missed
    private lazy var gaps = RobotGaps(survey: survey, readings: survey.readings)
    private var showsGaps = false
    private var driven: Float = 0                        // meters of the trip back
    private static let tripSpeed: Float = 1.2            // meters a second on screen
    private var gapFloor: Entity?
    private var tripLine: Entity?
    private var drawnChecked: [Bool]?
    private var pins: [UIButton] = []
    private static let missedColor = UIColor(red: 0.66, green: 0.33, blue: 0.97, alpha: 1)

    private let modeControl = UISegmentedControl(items: ["The drive", "What we missed"])
    private let badge = UILabel()
    private let badgeBox = UIView()
    private let noteLabel = UILabel()
    private var legendView: UIView?
    private let playButton = UIButton(type: .system)
    private let slider = UISlider()
    private let clockLabel = UILabel()
    private let hintLabel = UILabel()

    // Turning the model without AR
    private let camera = PerspectiveCamera()
    private var yaw: Float = -0.9, pitch: Float = 0.95, distance: Float = 1.15

    static func opening() -> UIViewController {
        guard let folder = Bundle.main.url(forResource: "RobotSurveys", withExtension: nil)?.appendingPathComponent("LUNL"),
              let survey = try? RobotSurvey(folder: folder) else {
            let alert = UIAlertController(title: "Couldn't open the robot survey", message: "Its files are missing from the app.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            return alert
        }
        let nav = UINavigationController(rootViewController: RobotSurveyViewController(survey: survey))
        nav.modalPresentationStyle = .fullScreen
        return nav
    }

    init(survey: RobotSurvey) {
        self.survey = survey
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        title = survey.info.title
        view.backgroundColor = .black
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        let about = UIBarButtonItem(image: UIImage(systemName: "info.circle"), primaryAction: UIAction { [weak self] _ in self?.showAbout() })
        about.accessibilityLabel = "What's real and what's assumed"
        navigationItem.rightBarButtonItem = about
        setupPanel()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if started { runSession() } else { DispatchQueue.main.async { [weak self] in self?.start() } }     // making the 3D view is slow: show the screen first
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setPlaying(false)
        if started, Self.hasAR { arView.session.pause() }
    }

    private func start() {
        guard !started, view.window != nil else { return }
        started = true
        // Same as the Workspace: shadows crashed the GPU on a big scan, and a planning view doesn't need them
        arView.renderOptions.formUnion([.disableGroundingShadows, .disableMotionBlur, .disableDepthOfField, .disableAREnvironmentLighting])
        arView.frame = view.bounds
        arView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(arView, at: 0)
        buildRoom()
        updates = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in self?.tick(event.deltaTime) }
        if Self.hasAR {
            runSession()
            arView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(placeTapped(_:))))
        } else {
            arView.environment.background = .color(UIColor(white: 0.12, alpha: 1))
            let holder = AnchorEntity(world: .zero)
            holder.addChild(camera)
            arView.scene.addAnchor(holder)
            place(at: matrix_identity_float4x4)
            aimCamera()
            arView.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(turned(_:))))
            arView.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(zoomed(_:))))
        }
        show(time: survey.duration)                      // opens on the finished map. Play starts it over
    }

    private func runSession() {
        guard Self.hasAR else { return }
        let configuration = ARWorldTrackingConfiguration()
        configuration.planeDetection = [.horizontal]
        arView.session.run(configuration)
    }

    // MARK: - Placing

    @objc private func placeTapped(_ g: UITapGestureRecognizer) {
        guard anchor == nil else { return }
        guard case .normal? = arView.session.currentFrame?.camera.trackingState else { hintLabel.text = "Move the phone a little, then tap again."; return }
        let point = g.location(in: arView)
        let hits = [ARRaycastQuery.Target.existingPlaneGeometry, .estimatedPlane].flatMap { arView.raycast(from: point, allowing: $0, alignment: .horizontal) }
        guard let hit = hits.first(where: { $0.worldTransform.columns.3.y < arView.cameraTransform.translation.y }) else {
            hintLabel.text = "No surface there yet. Point at the floor or a table."
            return
        }
        place(at: hit.worldTransform)
    }

    private func place(at transform: simd_float4x4) {
        // The middle of the room sits on the spot, so it turns and scales around its middle
        let corners = survey.footprint.flatMap { $0 }
        let lo = corners.reduce(corners[0], simd_min), hi = corners.reduce(corners[0], simd_max)
        content.position = SIMD3(-(lo.x + hi.x) / 2, 0, -(lo.y + hi.y) / 2)

        let root = ModelEntity()
        root.addChild(content)
        root.scale = SIMD3(repeating: 0.1)               // 1:10, like the Workspace
        let size = SIMD3(hi.x - lo.x, Self.wallsDrawn, hi.y - lo.y)
        root.collision = CollisionComponent(shapes: [.generateBox(size: size).offsetBy(translation: SIMD3(0, size.y / 2, 0))])
        let spot = AnchorEntity(world: transform)
        spot.addChild(root)
        arView.scene.addAnchor(spot)
        if Self.hasAR { arView.installGestures([.translation, .rotation, .scale], for: root) }
        anchor = spot
        hintLabel.text = Self.hasAR ? "Pinch to scale, twist to turn, drag to move. Then press play." : "Drag to turn, pinch to zoom. Then press play."
    }

    private func aimCamera() {
        let turn = simd_quatf(angle: yaw, axis: [0, 1, 0]) * simd_quatf(angle: -pitch, axis: [1, 0, 0])
        camera.camera.near = 0.01
        camera.orientation = turn
        camera.position = turn.act([0, -0.14 * distance, distance])               // a bit low, so the room sits above the panel
    }

    @objc private func turned(_ g: UIPanGestureRecognizer) {
        let d = g.translation(in: arView)
        g.setTranslation(.zero, in: arView)
        yaw -= Float(d.x) * 0.006
        pitch = min(1.5, max(0.1, pitch + Float(d.y) * 0.006))
        aimCamera()
    }

    @objc private func zoomed(_ g: UIPinchGestureRecognizer) {
        distance = min(4, max(0.2, distance / max(Float(g.scale), 0.01)))
        g.scale = 1
        aimCamera()
    }

    // MARK: - The room

    private func buildRoom() {
        func clear(_ color: UIColor, _ opacity: Float) -> UnlitMaterial {
            var m = UnlitMaterial(color: color)
            m.blending = .transparent(opacity: .init(floatLiteral: opacity))
            return m
        }
        // The floor, cell by cell, because its outline isn't a rectangle
        if let grid = HeatMapBuilder.build(readings: [survey.readings[0]], detector: RobotSurvey.countsOnly, footprint: survey.footprint),
           let mesh = Self.tiles(grid) {
            let floor = ModelEntity(mesh: mesh, materials: [clear(UIColor(white: 0.8, alpha: 1), 0.7)])
            RoomModelBuilder.setDrawOrder(floor, 0)
            content.addChild(floor)
        }
        let height = min(Self.wallsDrawn, survey.info.wallHeight)
        for (i, w) in survey.layout.wallSegmentsWithDoorways().enumerated() {
            let along = w.b - w.a, length = simd_length(along), middle = (w.a + w.b) / 2
            guard length > 0.01 else { continue }
            let wall = ModelEntity(mesh: .generateBox(size: SIMD3(length, height, 0.06)), materials: [clear(.white, 0.22)])
            wall.position = SIMD3(middle.x, height / 2, middle.y)
            wall.orientation = simd_quatf(angle: -atan2(along.y, along.x), axis: [0, 1, 0])
            RoomModelBuilder.setDrawOrder(wall, 100 + Int32(i))
            content.addChild(wall)
        }
        for o in survey.layout.objects {
            let h = survey.info.objectHeight
            let box = ModelEntity(mesh: .generateBox(size: SIMD3(o.halfWidth * 2, h, o.halfDepth * 2)),
                                  materials: [clear(UIColor(red: 0.42, green: 0.50, blue: 0.62, alpha: 1), 0.55)])       // see-through: the hot spot is right next to it
            box.position = SIMD3(o.center.x, h / 2, o.center.y)
            box.orientation = simd_quatf(angle: -atan2(o.axisX.y, o.axisX.x), axis: [0, 1, 0])
            RoomModelBuilder.setDrawOrder(box, 90)
            content.addChild(box)
        }

        // A simple marker for the robot, not its real shape. The front is +x. The ball is where the detector was.
        func part(_ size: SIMD3<Float>, at p: SIMD3<Float>, _ color: UIColor) {
            let e = ModelEntity(mesh: .generateBox(size: size, cornerRadius: 0.02), materials: [UnlitMaterial(color: color)])
            e.position = p
            robot.addChild(e)
        }
        part([0.36, 0.12, 0.24], at: [0, 0.13, 0], UIColor(red: 0.98, green: 0.72, blue: 0.10, alpha: 1))
        part([0.40, 0.12, 0.06], at: [0, 0.07, 0.15], UIColor(white: 0.12, alpha: 1))
        part([0.40, 0.12, 0.06], at: [0, 0.07, -0.15], UIColor(white: 0.12, alpha: 1))
        part([0.03, 0.06, 0.16], at: [0.18, 0.14, 0], UIColor(white: 0.95, alpha: 1))
        part([0.03, 0.20, 0.03], at: [0, 0.28, 0], UIColor(white: 0.7, alpha: 1))
        let ball = ModelEntity(mesh: .generateSphere(radius: 0.05), materials: [UnlitMaterial(color: .white)])
        ball.position = [0, 0.39, 0]
        robot.addChild(ball)
        content.addChild(robot)
    }

    private static func tiles(_ g: HeatMapGrid, only cells: [Bool]? = nil) -> MeshResource? {
        let cells = cells ?? g.inside
        guard cells.contains(true) else { return nil }
        var points: [SIMD3<Float>] = [], triangles: [UInt32] = []
        let r = g.resolution
        for row in 0..<g.height {
            for col in 0..<g.width where cells[row * g.width + col] {
                let x = g.originX + Float(col) * r, z = g.originZ + Float(row) * r, n = UInt32(points.count)
                points += [SIMD3(x, 0, z), SIMD3(x + r, 0, z), SIMD3(x + r, 0, z + r), SIMD3(x, 0, z + r)]
                triangles += [n, n + 2, n + 1, n, n + 3, n + 2]
            }
        }
        var d = MeshDescriptor(name: "Floor")
        d.positions = MeshBuffers.Positions(points)
        d.primitives = .triangles(triangles)
        return try? MeshResource.generate(from: [d])
    }

    // MARK: - Replay

    private func tick(_ seconds: Double) {
        if isPlaying, showsGaps, let gaps {
            show(driven: min(driven + Float(min(seconds, 0.1)) * Self.tripSpeed, gaps.tripLength))
            if driven >= gaps.tripLength { setPlaying(false) }
        } else if isPlaying {
            show(time: min(time + min(seconds, 0.1) * Self.speed, survey.duration))
            if time >= survey.duration { setPlaying(false) }
        }
        refreshHeat()
        if showsGaps { movePins() }
    }

    private func setPlaying(_ on: Bool) {
        if on, showsGaps, let gaps, driven >= gaps.tripLength - 0.01 { show(driven: 0) }
        if on, !showsGaps, time >= survey.duration - 0.5 { show(time: 0) }                    // at the end, play starts over
        isPlaying = on
        playButton.configuration?.image = UIImage(systemName: on ? "pause.fill" : "play.fill")
        playButton.accessibilityLabel = on ? "Pause" : showsGaps ? "Play the simulated trip back" : "Play the robot's drive"
        if on { hintLabel.text = showsGaps ? "Simulated: where the robot would go, and what it would check on the way." : nil }
    }

    // MARK: - What we missed

    private func setGapsShown(_ on: Bool) {
        setPlaying(false)
        showsGaps = on
        legendView?.isHidden = on
        trail?.isEnabled = !on
        gapFloor?.removeFromParent(); gapFloor = nil
        tripLine?.removeFromParent(); tripLine = nil
        pins.forEach { $0.removeFromSuperview() }
        pins = []
        drawnChecked = nil
        badge.text = on ? "Real gaps · the trip back is SIMULATED" : "Real robot readings · counts per second, not dose"
        badgeBox.backgroundColor = on ? UIColor(red: 0.42, green: 0.20, blue: 0.62, alpha: 0.95) : UIColor(red: 0.10, green: 0.42, blue: 0.30, alpha: 0.95)
        noteLabel.text = on ? "Purple = no reading within \(String(format: "%.1f", RobotSurvey.reach)) m. Unknown, not safe. White = the robot would check it on the way; there's still no reading."
                            : Self.driveNote
        slider.accessibilityLabel = on ? "How far along the trip back" : "Moment of the drive"
        slider.maximumValue = on ? max(gaps?.tripLength ?? 0, 0.1) : Float(survey.duration)
        show(time: survey.duration)                          // the finished heat map, both ways
        playButton.accessibilityLabel = on ? "Play the simulated trip back" : "Play the robot's drive"
        guard on, let gaps else { hintLabel.text = nil; return }
        if let line = Self.line(along: gaps.trip) {
            content.addChild(line)
            tripLine = line
        }
        for (i, stop) in gaps.stops.enumerated() {
            let pin = UIButton(type: .custom)
            pin.setTitle("\(i + 1)", for: .normal)
            pin.titleLabel?.font = .systemFont(ofSize: 15, weight: .bold)
            pin.backgroundColor = UIColor(red: 0.36, green: 0.13, blue: 0.60, alpha: 1)
            pin.layer.cornerRadius = 16
            pin.layer.borderWidth = 2
            pin.layer.borderColor = UIColor.white.cgColor
            pin.bounds = CGRect(x: 0, y: 0, width: 32, height: 32)
            pin.isHidden = true
            pin.accessibilityLabel = "Stop \(i + 1)"
            pin.addAction(UIAction { [weak self] _ in self?.hintLabel.text = self?.why(i, stop) }, for: .touchUpInside)
            view.insertSubview(pin, aboveSubview: arView)
            pins.append(pin)
        }
        show(driven: 0)
        hintLabel.text = gaps.stops.isEmpty ? "No gap here is big enough to send the robot back for."
            : "Go back to \(gaps.stops.count) place\(gaps.stops.count == 1 ? "" : "s"), in this order. Tap a number to see why, or press play."
    }

    private func why(_ i: Int, _ stop: RobotGaps.Stop) -> String {
        let hot = SurveyLayer.band(forFractionOfPeak: stop.nearby / survey.peak) >= RobotGaps.hotBand
        return "Stop \(i + 1): \(String(format: "%.1f", stop.area)) m² here was never checked. "
            + (hot ? "It's right beside hot floor, so it comes first." : "The floor around it read low (up to \(String(format: "%.1f", stop.nearby)) counts/s), but nobody measured here.")
    }

    /// Puts the robot this many meters into the trip back
    private func show(driven meters: Float) {
        guard let gaps else { return }
        driven = meters
        let p = gaps.place(after: meters)
        robot.position = SIMD3(p.position.x, 0, p.position.y)
        if let h = p.heading { robot.orientation = simd_quatf(angle: -atan2(h.y, h.x), axis: [0, 1, 0]) }
        if !slider.isTracking { slider.value = meters }
        let checked = gaps.wouldCheck(after: meters)
        guard checked != drawnChecked else { return }
        drawnChecked = checked
        let before = Int((gaps.checkedShare * 100).rounded())
        let now = Int(((gaps.checkedShare + gaps.area(checked) / max(gaps.area(gaps.floor), 0.0001)) * 100).rounded())
        clockLabel.text = now == before ? "\(before)% of the floor was checked" : "\(before)% checked → would be \(now)%"
        gapFloor?.removeFromParent()
        let layer = Entity()
        for (cells, color, opacity) in [(gaps.missed.indices.map { gaps.missed[$0] && !checked[$0] }, Self.missedColor, Float(0.8)), (checked, UIColor.white, 0.75)] {
            guard let mesh = Self.tiles(gaps.grid, only: cells) else { continue }
            var m = UnlitMaterial(color: color)
            m.blending = .transparent(opacity: .init(floatLiteral: opacity))
            let tiles = ModelEntity(mesh: mesh, materials: [m])
            tiles.position.y = 0.02
            RoomModelBuilder.setDrawOrder(tiles, 12)         // over the heat map's tiles, under the walls
            layer.addChild(tiles)
        }
        content.addChild(layer)
        gapFloor = layer
    }

    /// The numbers are flat buttons kept over their spots, so they read the right way up from any side
    private func movePins() {
        guard let gaps else { return }
        for (pin, stop) in zip(pins, gaps.stops) {
            let world = content.convert(position: SIMD3(stop.position.x, 0.25, stop.position.y), to: nil)
            let camera = arView.cameraTransform, ahead = simd_dot(world - camera.translation, camera.rotation.act([0, 0, -1])) > 0
            guard anchor != nil, ahead, let p = arView.project(world) else { pin.isHidden = true; continue }
            pin.center = arView.convert(p, to: view)
            pin.isHidden = false
        }
    }

    private static func line(along path: [SIMD2<Float>]) -> Entity? {
        let line = Entity()
        for (a, b) in zip(path, path.dropFirst()) {
            let d = b - a, length = simd_length(d)
            guard length > 0.001 else { continue }
            // Dashes: a plan, not a drive that happened
            var at: Float = 0
            while at < length {
                let dash = min(0.14, length - at), p = a + d / length * (at + dash / 2)
                let e = ModelEntity(mesh: .generateBox(size: [dash, 0.02, 0.04]), materials: [UnlitMaterial(color: .white)])
                e.position = SIMD3(p.x, 0.05, p.y)
                e.orientation = simd_quatf(angle: -atan2(d.y, d.x), axis: [0, 1, 0])
                line.addChild(e)
                at += 0.24
            }
        }
        return line.children.isEmpty ? nil : line
    }

    /// Puts everything at this moment of the drive
    private func show(time t: Double) {
        time = t
        let p = survey.position(at: t)
        robot.position = SIMD3(p.x, 0, p.z)
        if let h = survey.heading(at: t) { robot.orientation = simd_quatf(angle: -atan2(h.y, h.x), axis: [0, 1, 0]) }
        if !slider.isTracking { slider.value = Float(t) }
        let counts = survey.readings[max(0, survey.count(at: t) - 1)].counts
        clockLabel.text = "\(Self.clock(t)) of \(Self.clock(survey.duration)) · now \(counts) count\(counts == 1 ? "" : "s")/s"
    }

    private static func clock(_ t: Double) -> String { String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }

    /// The heat map is worked out off the main thread, one at a time, always from the newest moment
    private func refreshHeat() {
        let count = max(1, survey.count(at: time))
        guard count != drawnCount, !isBuilding else { return }
        isBuilding = true
        let survey = survey
        Task { [weak self] in
            let grid = await Task.detached(priority: .userInitiated) { survey.heatMap(from: Array(survey.readings.prefix(count))) }.value
            guard let self else { return }
            self.isBuilding = false
            self.drawnCount = count
            self.heat?.removeFromParent()
            self.trail?.removeFromParent()
            if let grid {
                let layer = HeatMapLayer.make(grid: grid, peak: survey.peak, floorY: 0)
                self.content.addChild(layer)
                self.heat = layer
            }
            if let line = SurveyLayer.makeTrail(Array(survey.readings.prefix(count))) {
                if let end = Array(line.children).last { end.removeFromParent() }     // the ball at the end: the robot is there
                self.content.addChild(line)
                line.isEnabled = !self.showsGaps
                self.trail = line
            }
        }
    }

    // MARK: - Labels and controls

    private func label(_ text: String, _ style: UIFont.TextStyle, _ color: UIColor = .white) -> UILabel {
        let l = UILabel()
        l.text = text
        l.textColor = color
        l.font = .preferredFont(forTextStyle: style)
        l.adjustsFontForContentSizeCategory = true
        l.numberOfLines = 0
        return l
    }

    private static let driveNote = "Counts per second. Green doesn't mean safe. Bare floor = the robot didn't get close enough to say."

    private func setupPanel() {
        badge.text = "Real robot readings · counts per second, not dose"
        badge.textColor = .white
        badge.font = .preferredFont(forTextStyle: .footnote)
        badge.numberOfLines = 0
        modeControl.selectedSegmentIndex = 0
        modeControl.overrideUserInterfaceStyle = .dark
        modeControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            guard self.anchor != nil else { self.modeControl.selectedSegmentIndex = 0; return }      // no room placed yet
            self.setGapsShown(self.modeControl.selectedSegmentIndex == 1)
        }, for: .valueChanged)
        badge.textAlignment = .center
        badgeBox.backgroundColor = UIColor(red: 0.10, green: 0.42, blue: 0.30, alpha: 0.95)
        badgeBox.layer.cornerRadius = 8

        playButton.configuration = {
            var c = UIButton.Configuration.filled()
            c.image = UIImage(systemName: "play.fill")
            c.cornerStyle = .capsule
            return c
        }()
        playButton.accessibilityLabel = "Play the robot's drive"
        playButton.addAction(UIAction { [weak self] _ in guard let self, self.anchor != nil else { return }; self.setPlaying(!self.isPlaying) }, for: .touchUpInside)
        playButton.setContentHuggingPriority(.required, for: .horizontal)
        slider.maximumValue = Float(survey.duration)
        slider.accessibilityLabel = "Moment of the drive"
        slider.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.setPlaying(false)
            if self.showsGaps { self.show(driven: self.slider.value) } else { self.show(time: Double(self.slider.value)) }
        }, for: .valueChanged)

        clockLabel.textColor = .white
        clockLabel.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .medium)
        hintLabel.textColor = .white
        hintLabel.font = .preferredFont(forTextStyle: .footnote)
        hintLabel.numberOfLines = 0
        hintLabel.text = Self.hasAR ? "Point at the floor or a table and tap to place the room." : "Opening the room…"

        let controls = UIStackView(arrangedSubviews: [playButton, slider])
        controls.spacing = 12
        controls.alignment = .center

        // What the colors mean, in the detector's own numbers
        let edges = SurveyLayer.bandEdges.map { $0 * survey.peak }
        func n(_ v: Double) -> String { String(format: v < 10 ? "%.1f" : "%.0f", v) }
        let texts = ["< \(n(edges[0]))"] + (1..<edges.count).map { "\(n(edges[$0 - 1]))–\(n(edges[$0]))" } + ["> \(n(edges[edges.count - 1]))"]
        let legend = UIStackView(arrangedSubviews: zip(SurveyLayer.bandColors, texts).map { color, text in
            let swatch = UIView()
            swatch.backgroundColor = color
            swatch.layer.cornerRadius = 2
            swatch.heightAnchor.constraint(equalToConstant: 8).isActive = true
            let caption = label(text, .caption2)
            caption.textAlignment = .center
            let s = UIStackView(arrangedSubviews: [swatch, caption])
            s.axis = .vertical
            s.spacing = 3
            return s
        })
        legend.distribution = .fillEqually
        legend.spacing = 4
        legendView = legend
        noteLabel.text = Self.driveNote
        noteLabel.textColor = UIColor.white.withAlphaComponent(0.75)
        noteLabel.font = .preferredFont(forTextStyle: .caption2)
        noteLabel.numberOfLines = 0
        let credit = label("Data: University of Manchester, CC BY 4.0", .caption2, UIColor.white.withAlphaComponent(0.75))

        let stack = UIStackView(arrangedSubviews: [modeControl, hintLabel, clockLabel, controls, legend, noteLabel, credit])
        stack.axis = .vertical
        stack.spacing = 8
        let panel = UIView()
        panel.backgroundColor = UIColor(white: 0.08, alpha: 0.88)
        panel.layer.cornerRadius = 16
        for (inner, outer, inset) in [(badge as UIView, badgeBox, CGFloat(8)), (stack, panel, 14)] {
            inner.translatesAutoresizingMaskIntoConstraints = false
            outer.translatesAutoresizingMaskIntoConstraints = false
            outer.addSubview(inner)
            view.addSubview(outer)
            NSLayoutConstraint.activate([
                inner.topAnchor.constraint(equalTo: outer.topAnchor, constant: inset), inner.bottomAnchor.constraint(equalTo: outer.bottomAnchor, constant: -inset),
                inner.leadingAnchor.constraint(equalTo: outer.leadingAnchor, constant: inset), inner.trailingAnchor.constraint(equalTo: outer.trailingAnchor, constant: -inset),
            ])
        }
        let g = view.safeAreaLayoutGuide
        let width = panel.widthAnchor.constraint(equalTo: g.widthAnchor, constant: -24)
        width.priority = .init(999)                          // gives way to the 520 limit when the phone is sideways
        NSLayoutConstraint.activate([
            badgeBox.topAnchor.constraint(equalTo: g.topAnchor, constant: 8),
            badgeBox.centerXAnchor.constraint(equalTo: g.centerXAnchor),
            badgeBox.widthAnchor.constraint(lessThanOrEqualTo: g.widthAnchor, constant: -24),
            panel.centerXAnchor.constraint(equalTo: g.centerXAnchor),
            width,
            panel.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
            panel.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -8),
            playButton.widthAnchor.constraint(equalToConstant: 52), playButton.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    private func showAbout() {
        let i = survey.info
        let text = """
        Real: the readings, the path, and where the walls and the big object are.

        Assumed: every height, because the robot's map is flat. Walls are drawn \(String(format: "%.1f", Self.wallsDrawn)) m tall so you can look in, the object \(String(format: "%.1f", i.objectHeight)) m. The robot is a simple marker, not its real shape. Small things on the map are left out.

        What we missed: the gaps are real, worked out from where the robot drove. The trip back is simulated. It shows which floor the robot would check, never what it would read. The \(String(format: "%.1f", RobotSurvey.reach)) m limit comes from testing this heat map on hidden readings. How much space the robot needs is assumed.

        No dose: that needs the calibration of the robot's detector, which we don't have.

        Changed from the original: turned into this app's directions, and the walls traced from the map.

        \(i.source)
        \(i.url)
        """
        let alert = UIAlertController(title: "What's real here", message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}
