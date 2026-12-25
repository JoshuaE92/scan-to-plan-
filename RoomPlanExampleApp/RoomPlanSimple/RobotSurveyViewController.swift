/*
Scan-to-Plan addition.

Shows a real robot's survey (RobotSurvey.swift): the room in 3D, and a replay of the drive.
Press play and the robot drives its real path while the heat map fills in behind it.
"Next drone" shows what that scan still doesn't tell us and plays the flight that would fix the most on one battery
(NextFlight.swift). That flight is SIMULATED: it shows what would get measured, and never makes up a reading.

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

    // Next drone
    private var flight: NextFlight?
    private var flightNumber = 1
    private var planText = ""
    private var showsFlight = false
    private var flown = 0.0                              // seconds into the flight
    private var battery: Float = 0                       // seconds
    private var planning = 0                             // goes up with every new plan, so an old answer can't replace a newer one
    private var unknownFloor: Entity?
    private var flightLine: Entity?
    private var drawnKnowledge: [NextFlight.Knowledge?]?
    private var drawnAt = -100.0                         // the moment the floor colors were last worked out
    private var pins: [(button: UIButton, spot: SIMD2<Float>)] = []
    private let drone = Entity()
    private var rotors: [Entity] = []
    private static let neverColor = UIColor(red: 0.66, green: 0.33, blue: 0.97, alpha: 1)
    private static let quickLookColor = UIColor(red: 0.45, green: 0.62, blue: 1.00, alpha: 1)

    private let batteryBar = UIProgressView(progressViewStyle: .default)
    private let batteryLabel = UILabel()
    private let batteryControl = UISegmentedControl()
    private let nextButton = UIButton(type: .system)
    private lazy var batteryChoices: [(title: String, seconds: Float)] =
        [("3 min", 180), ("5 min", 300), ("6:43 like robot", Float(survey.duration)), ("10 min", 600), ("15 min", 900)]
    private var flightViews: [UIView] = []

    private let modeControl = UISegmentedControl(items: ["First scan", "Next drone"])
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
        buildDrone()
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
        if isPlaying, showsFlight, let flight {
            show(flown: min(flown + min(seconds, 0.1) * Self.speed, Double(flight.duration)))
            if flown >= Double(flight.duration) { setPlaying(false) }
        } else if isPlaying {
            show(time: min(time + min(seconds, 0.1) * Self.speed, survey.duration))
            if time >= survey.duration { setPlaying(false) }
        }
        refreshHeat()
        if showsFlight {
            movePins()
            for (i, rotor) in rotors.enumerated() { rotor.orientation = simd_quatf(angle: (i % 2 == 0 ? 1 : -1) * Float(seconds) * 25, axis: [0, 1, 0]) * rotor.orientation }
        }
    }

    private func setPlaying(_ on: Bool) {
        if on, showsFlight {
            guard let flight, !flight.stops.isEmpty else { return }
            if flown >= Double(flight.duration) - 0.01 { show(flown: 0) }
        }
        if on, !showsFlight, time >= survey.duration - 0.5 { show(time: 0) }                    // at the end, play starts over
        isPlaying = on
        playButton.configuration?.image = UIImage(systemName: on ? "pause.fill" : "play.fill")
        playButton.accessibilityLabel = on ? "Pause" : showsFlight ? "Play the simulated flight" : "Play the robot's drive"
        if on { hintLabel.text = showsFlight ? "Simulated flight. It shows what would get measured, not what the readings would be." : nil }
    }

    // MARK: - Next drone

    private func setFlightShown(_ on: Bool) {
        setPlaying(false)
        showsFlight = on
        legendView?.isHidden = on
        flightViews.forEach { $0.isHidden = !on }
        trail?.isEnabled = !on
        robot.isEnabled = !on
        drone.isEnabled = false
        clearFlight()
        badge.text = on ? "SIMULATED flight · planned from a real scan" : "Real robot readings · counts per second, not dose"
        badgeBox.backgroundColor = on ? UIColor(red: 0.42, green: 0.20, blue: 0.62, alpha: 0.95) : UIColor(red: 0.10, green: 0.42, blue: 0.30, alpha: 0.95)
        noteLabel.text = on ? "Unknown doesn't mean safe. Enough readings doesn't either." : Self.driveNote
        slider.accessibilityLabel = on ? "Moment of the flight" : "Moment of the drive"
        slider.maximumValue = Float(survey.duration)
        show(time: survey.duration)                          // the finished heat map, both ways
        playButton.accessibilityLabel = on ? "Play the simulated flight" : "Play the robot's drive"
        hintLabel.text = nil
        if on { planFlight(after: nil) } else { planning += 1; flight = nil }
    }

    private func clearFlight() {
        unknownFloor?.removeFromParent(); unknownFloor = nil
        flightLine?.removeFromParent(); flightLine = nil
        pins.forEach { $0.button.removeFromSuperview() }
        pins = []
        drawnKnowledge = nil
        drawnAt = -100
        nextButton.isHidden = true
    }

    /// Works out the flight off the main thread, then shows it
    private func planFlight(after previous: NextFlight?) {
        setPlaying(false)
        planning += 1
        let ticket = planning, survey = survey, battery = battery
        flight = nil
        clockLabel.text = "Planning the flight…"
        Task { [weak self] in
            let plan = await Task.detached(priority: .userInitiated) { NextFlight(survey: survey, readings: survey.readings, battery: battery, after: previous) }.value
            guard let self, self.planning == ticket, self.showsFlight else { return }
            self.flightNumber = previous == nil ? 1 : self.flightNumber + 1
            self.present(plan)
        }
    }

    private func present(_ plan: NextFlight?) {
        clearFlight()
        flight = plan
        drone.isEnabled = plan != nil
        guard let plan else { clockLabel.text = "Couldn't plan a flight for this scan."; return }
        if let line = Self.line(along: plan.path) {
            content.addChild(line)
            flightLine = line
        }
        for (i, stop) in plan.stops.enumerated() { addPin(stop, number: i + 1) }
        for stop in plan.later { addPin(stop, number: nil) }
        slider.maximumValue = max(plan.duration, 0.1)
        show(flown: 0)
        let all = plan.stops.count + plan.later.count
        if all == 0 { planText = "Nothing big enough is left that this drone could reach." }
        else if plan.stops.isEmpty { planText = "This battery isn't enough to reach a useful spot and get home." }
        else {
            planText = (flightNumber > 1 ? "Flight \(flightNumber). " : "")
                + (plan.later.isEmpty ? "Go to \(all) place\(all == 1 ? "" : "s")." : "\(plan.stops.count) of \(all) places fit on this battery.")
                + " Tap a pin to see why, or press play."
        }
        if plan.cannotMeasure >= 0.25 { planText += " This drone can't get close enough to \(String(format: "%.1f", plan.cannotMeasure)) m² of unknown floor." }
        hintLabel.text = planText
    }

    private func addPin(_ stop: NextFlight.Stop, number: Int?) {
        let pin = Pin(type: .custom)
        var isPhoto = false
        if case .photo = stop.reason { isPhoto = true }
        if isPhoto {
            pin.setImage(UIImage(systemName: "camera.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)), for: .normal)
            pin.tintColor = .white
        } else {
            pin.setTitle(number.map(String.init) ?? "?", for: .normal)
            pin.titleLabel?.font = .systemFont(ofSize: 14, weight: .bold)
        }
        pin.backgroundColor = number == nil ? UIColor(white: 0.35, alpha: 1) : UIColor(red: 0.36, green: 0.13, blue: 0.60, alpha: 1)
        pin.bounds = CGRect(x: 0, y: 0, width: 28, height: 28)
        pin.layer.cornerRadius = 14
        pin.layer.borderWidth = 2
        pin.layer.borderColor = UIColor.white.cgColor
        pin.isHidden = true
        pin.accessibilityLabel = (number.map { "Stop \($0)" } ?? "Left for another flight") + (isPhoto ? ", photo" : "")
        pin.addAction(UIAction { [weak self] _ in self?.hintLabel.text = Self.why(stop, number: number) }, for: .touchUpInside)
        view.insertSubview(pin, aboveSubview: arView)
        pins.append((pin, stop.position))
    }

    private static func why(_ stop: NextFlight.Stop, number: Int?) -> String {
        var text = number.map { "Stop \($0): " } ?? "Not on this battery: "
        switch stop.reason {
        case .photo:
            text += "take a photo. There's something big here and the scan can't say what it is."
            if stop.isBesideHot { text += " The highest readings are right beside it." }
        case let .floor(never, quickLook):
            var parts: [String] = []
            if never >= 0.05 { parts.append("\(String(format: "%.1f", never)) m² was never measured") }
            if quickLook >= 0.05 { parts.append("\(String(format: "%.1f", quickLook)) m² only got a quick look") }
            text += parts.joined(separator: " and ") + "."
            if stop.isBesideHot { text += " It's near high readings, so it matters more." }
        }
        return text
    }

    /// Puts the drone at this moment of the flight
    private func show(flown t: Double) {
        guard let flight else { return }
        flown = t
        let p = flight.place(at: Float(t))
        drone.position = SIMD3(p.position.x, 0, p.position.y)
        if let h = p.heading { drone.orientation = simd_quatf(angle: -atan2(h.y, h.x), axis: [0, 1, 0]) }
        if !slider.isTracking { slider.value = Float(t) }
        let left = max(0, flight.battery - Float(t))
        batteryBar.progress = left / flight.battery
        batteryBar.progressTintColor = left > flight.battery * 0.5 ? .systemGreen : left > flight.reserve ? .systemYellow : .systemOrange
        batteryLabel.text = "Battery \(Self.clock(Double(left))) left · \(flight.stopsDone(at: Float(t))) of \(flight.stops.count) stops done"

        // Home again (by playing or by dragging): what one battery got, and what it didn't
        let isHome = !flight.stops.isEmpty && t >= Double(flight.duration) - 0.01
        if isHome != !nextButton.isHidden { isHome ? showResult() : leaveResult() }

        // While it plays, a few times a second is enough for the floor
        guard !isPlaying || isHome || abs(t - drawnAt) >= 2 else { return }
        drawnAt = t
        let now = flight.knowledge(at: Float(t))
        guard now != drawnKnowledge else { return }
        drawnKnowledge = now
        func percent(_ k: [NextFlight.Knowledge?]) -> Int { Int((NextFlight.share(k, .enough) * 100).rounded()) }
        let before = percent(flight.knowledge(at: 0)), after = percent(now)
        // A plan is not a measurement: only the first scan's number is a fact
        clockLabel.text = flightNumber > 1 ? "If flight \(flightNumber - 1) went as planned: \(before)%" + (after == before ? "" : " → would be \(after)%")
            : after == before ? "\(before)% of the floor has enough readings" : "Enough readings: \(before)% → would be \(after)%"
        let start = flight.knowledge(at: 0)
        unknownFloor?.removeFromParent()
        let layer = Entity()
        for (cells, color) in [(now.map { $0 == .never }, Self.neverColor), (now.map { $0 == .quickLook }, Self.quickLookColor),
                               (now.indices.map { now[$0] == .enough && start[$0] != .enough }, UIColor.white)] {
            guard let mesh = Self.tiles(flight.grid, only: cells) else { continue }
            var m = UnlitMaterial(color: color)
            m.blending = .transparent(opacity: 0.85)
            let tiles = ModelEntity(mesh: mesh, materials: [m])
            tiles.position.y = 0.025
            RoomModelBuilder.setDrawOrder(tiles, 12)         // over the heat map's tiles, under the walls
            layer.addChild(tiles)
        }
        content.addChild(layer)
        unknownFloor = layer
    }

    private func showResult() {
        guard let flight else { return }
        let end = flight.knowledge(at: flight.duration), open = 100 - Int((NextFlight.share(end, .enough) * 100).rounded())
        hintLabel.text = "Home with \(Self.clock(Double(flight.battery - flight.duration))) of battery left. \(open)% would still need a closer look."
        nextButton.isHidden = false
    }

    private func leaveResult() {
        hintLabel.text = planText
        nextButton.isHidden = true
    }

    /// Small on screen, easier to hit than it looks
    private final class Pin: UIButton {
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { bounds.insetBy(dx: -8, dy: -8).contains(point) }
    }

    private func buildDrone() {
        func part(_ mesh: MeshResource, _ color: UIColor, at p: SIMD3<Float>, turned: Float = 0) -> ModelEntity {
            let e = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: color)])
            e.position = p
            e.orientation = simd_quatf(angle: turned, axis: [0, 1, 0])
            drone.addChild(e)
            return e
        }
        // A marker, not a real model. The front is +x. It flies at the height the robot's detector was
        let y: Float = 0.39, dark = UIColor(white: 0.13, alpha: 1)
        _ = part(.generateBox(size: [0.20, 0.07, 0.13], cornerRadius: 0.03), .white, at: [0, y, 0])
        _ = part(.generateBox(size: [0.03, 0.04, 0.07], cornerRadius: 0.01), UIColor(red: 0.98, green: 0.72, blue: 0.10, alpha: 1), at: [0.10, y, 0])
        for turn in [Float.pi / 4, -Float.pi / 4] { _ = part(.generateBox(size: [0.46, 0.02, 0.03]), dark, at: [0, y + 0.01, 0], turned: turn) }
        for (x, z) in [(1, 1), (1, -1), (-1, -1), (-1, 1)] as [(Float, Float)] {
            let spot = SIMD3<Float>(x * 0.163, y + 0.045, z * 0.163)
            _ = part(.generateBox(size: [0.035, 0.05, 0.035], cornerRadius: 0.01), dark, at: spot - [0, 0.02, 0])
            rotors.append(part(.generateBox(size: [0.20, 0.008, 0.022]), UIColor(white: 0.75, alpha: 1), at: spot))
        }
        // The floor it can measure from here
        var glow = UnlitMaterial(color: UIColor(red: 0.35, green: 0.95, blue: 1, alpha: 1))
        glow.blending = .transparent(opacity: 0.30)
        let circle = ModelEntity(mesh: .generatePlane(width: RobotSurvey.reach * 2, depth: RobotSurvey.reach * 2, cornerRadius: RobotSurvey.reach), materials: [glow])
        circle.position.y = 0.04
        RoomModelBuilder.setDrawOrder(circle, 14)
        drone.addChild(circle)
        drone.isEnabled = false
        content.addChild(drone)
    }

    /// The numbers are flat buttons kept over their spots, so they read the right way up from any side
    private func movePins() {
        for (pin, spot) in pins {
            let world = content.convert(position: SIMD3(spot.x, 0.1, spot.y), to: nil)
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
                line.isEnabled = !self.showsFlight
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
            self.setFlightShown(self.modeControl.selectedSegmentIndex == 1)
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
            if self.showsFlight { self.show(flown: Double(self.slider.value)) } else { self.show(time: Double(self.slider.value)) }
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

        // Next drone: battery, and what the unknown colors mean
        battery = Float(survey.duration)
        for (i, c) in batteryChoices.enumerated() { batteryControl.insertSegment(withTitle: c.title, at: i, animated: false) }
        batteryControl.selectedSegmentIndex = 2
        batteryControl.apportionsSegmentWidthsByContent = true
        batteryControl.overrideUserInterfaceStyle = .dark
        batteryControl.accessibilityLabel = "Battery"
        batteryControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.battery = self.batteryChoices[self.batteryControl.selectedSegmentIndex].seconds
            self.planFlight(after: nil)
        }, for: .valueChanged)
        batteryLabel.textColor = .white
        batteryLabel.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .regular)
        batteryBar.trackTintColor = UIColor(white: 1, alpha: 0.2)
        nextButton.configuration = {
            var c = UIButton.Configuration.tinted()
            c.title = "Plan the flight after this one"
            c.buttonSize = .small
            return c
        }()
        nextButton.isHidden = true
        nextButton.addAction(UIAction { [weak self] _ in guard let self, let flight = self.flight else { return }; self.planFlight(after: flight) }, for: .touchUpInside)
        let key = UIStackView(arrangedSubviews: [(Self.neverColor, "Never measured"), (Self.quickLookColor, "Quick look only"), (UIColor.white, "Would have enough")].map { color, text in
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
        key.distribution = .fillEqually
        key.spacing = 6
        let batteryRow = UIStackView(arrangedSubviews: [batteryLabel, batteryBar])
        batteryRow.axis = .vertical
        batteryRow.spacing = 5
        flightViews = [batteryRow, batteryControl, key]
        flightViews.forEach { $0.isHidden = true }
        noteLabel.text = Self.driveNote
        noteLabel.textColor = UIColor.white.withAlphaComponent(0.75)
        noteLabel.font = .preferredFont(forTextStyle: .caption2)
        noteLabel.numberOfLines = 0
        let credit = label("Data: University of Manchester, CC BY 4.0", .caption2, UIColor.white.withAlphaComponent(0.75))

        let stack = UIStackView(arrangedSubviews: [modeControl, clockLabel, hintLabel, nextButton, batteryRow, controls, batteryControl, legend, key, noteLabel, credit])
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

        Next drone: what we don't know is real, worked out from where the robot drove and for how long. The drone, its battery and its flight are simulated. They show what would get measured, never what it would read.

        Assumed for the drone: it moves as slowly as the robot did (\(String(format: "%.2f", NextFlight.speed)) m/s, because a detector needs time), flies as low as the robot's detector, hovers \(Int(NextFlight.hoverSeconds)) s per stop and \(Int(NextFlight.photoSeconds)) s for a photo, and keeps \(Int(NextFlight.reserveShare * 100))% of the battery to spare. "Enough readings" means \(Int(NextFlight.enoughSeconds)) s of readings within \(String(format: "%.1f", RobotSurvey.reach)) m. That distance comes from testing this heat map, not from physics. A real pilot would set the real speed and height.

        It doesn't check: dose, contamination, other heights, or what's inside objects. It can't clear a room. A drone's wind can stir up loose contamination, so a ground robot may be the better choice there.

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
