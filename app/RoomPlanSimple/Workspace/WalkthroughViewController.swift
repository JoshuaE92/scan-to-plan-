/*
Scan-to-Plan addition (EXPERIMENT, not in PRD): Walkthrough Mode.
The same room.json, drawn at life size (scale 1), seen from a person's eye instead of from above.
Not an AR session: the camera is ours. Units are meters, y is up, same frame as the scan, the route and the tags.
*/

import UIKit
import RealityKit
import RoomPlan
import AudioToolbox
import Combine
import simd

final class WalkthroughViewController: UIViewController, UIGestureRecognizerDelegate {

    private let scan: ScanFolder
    private let room: CapturedRoom
    private let arView: ARView, borrowed: Bool           // borrowed = the Workspace's own, on devices without AR
    private let camera = PerspectiveCamera()
    private let coordLabel = UILabel()
    private let stick = JoystickView()
    private var presenter: PresentationPlayer?, presentButton = UIButton(type: .system), solidRoom: Entity?
    private var trainer: TrainingPlayer?, practiceButton = UIButton(type: .system)      // Rundown/TrainingPlayer.swift
    private var autoStep = 0                    // only for filming, see tick
    private var player: PlanPlayer?, planButton = UIButton(type: .system), stickLow: NSLayoutConstraint?
    private var watchFrom: TourGuide?, hiddenFor = 0.0, stillFor = 0.0                        // see keepInSight
    private var follows = false                 // your head turns with whoever is busy in the plan, until you look around yourself
    private var alarm = DoseAlarm(), doseBefore = 0.0, alarmFrame = UIView(), spots: GuideSpots?
    private var firstReading: SIMD2<Float>?, ours: [UIGestureRecognizer] = []
    private let haptic = UINotificationFeedbackGenerator()
    private var blockers: [Segment2D] = []      // walls (minus doorways) and object outlines, computed once
    private var roomBlockers: [Segment2D] = []  // the scan only (blockers = these + placed equipment)
    private var equipment: EquipmentEditor?     // same editor + equipment.json as Workspace
    private var measure: MeasureTool?           // same measure tool as Workspace
    // W3: the Workspace layers, seen from inside
    private var heatGrid: HeatMapGrid?
    private let doseLabel = PaddedLabel()
    private var isCutting = false
    private weak var measureItem: UIBarButtonItem?, addItem: UIBarButtonItem?
    private var doseTaken = 0.0                 // uSv, SIMULATED: dose rate at your feet x time, since you entered or tapped the label
    private let layerStack = UIStackView()
    private var layerEntities: [String: Entity] = [:]   // "Heat map" / "Route" / "Tags"
    private var layerOn: [String: Bool] = ["Heat map": true, "Route": true, "Tags": true]
    private var updateSubscription: Cancellable?
    private lazy var people = LivePeople(floorY: floorY, room: scan.url.appendingPathComponent("room.json"))       // the others, while the room is live (LiveUI.swift)
    private var tagsObserver: NSObjectProtocol?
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

    /// The Workspace under this screen owns the tags, so it opens the card
    var openTag: ((_ id: String, _ screen: UIViewController, _ whenGone: @escaping () -> Void) -> Void)?

    init(scan: ScanFolder, room: CapturedRoom, sharing view: ARView? = nil) {
        arView = view ?? ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        borrowed = view != nil
        self.scan = scan
        self.room = room
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    deinit { if let tagsObserver { NotificationCenter.default.removeObserver(tagsObserver) } }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Walkthrough"
        view.backgroundColor = .black

        arView.renderOptions.insert(.disableGroundingShadows)
        arView.renderOptions.insert(.disableMotionBlur)
        arView.renderOptions.insert(.disableDepthOfField)
        arView.environment.background = .color(UIColor(white: 0.12, alpha: 1))

        // The room at scale 1: no 0.1 like Workspace, so scene meters = scan meters
        floorY = RoomModelBuilder.floorY(of: room)
        let anchor = AnchorEntity(world: .zero)
        let solid = RoomModelBuilder.buildSolid(from: room)       // solid look, scan frame (not re-centered)
        solid.generateCollisionShapes(recursive: true)            // so a tap can find which surface it hit
        anchor.addChild(solid)
        solidRoom = solid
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
            firstReading = position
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
        editor.isClosed = scan.isClosed
        editor.team = Team.load(near: scan.url).colors
        editor.onShare = { [scan] old, new in LiveUI.shareEquipment(old, new, in: scan) }
        editor.onModeChange = { [weak self] in self?.showDoing() }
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
            self?.showDoing()
        }
        tool.onPoints = { LiveUI.mark.measure = $0 }
        showDoing()
        measure = tool
        let addItem = UIBarButtonItem(title: "＋ Equipment", primaryAction: UIAction { [weak self] _ in self?.measure?.setOn(false); self?.equipment?.openCatalog() })
        navigationItem.rightBarButtonItems = scan.isClosed ? [measureItem] : [addItem, measureItem]
        self.measureItem = measureItem; self.addItem = addItem

        let look = UIPanGestureRecognizer(target: self, action: #selector(lookPan(_:)))
        look.delegate = self
        arView.addGestureRecognizer(look)
        ours = [look]
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.delegate = self
        arView.addGestureRecognizer(tap)
        ours.append(tap)
        setupCoordLabel()
        setupStick()
        setupPresentButton()
        setupLayers(in: solid)                    // after the coordinate label: the dose label hangs under it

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
        let low = stick.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24)
        stickLow = low
        NSLayoutConstraint.activate([
            stick.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            low,
            stick.widthAnchor.constraint(equalToConstant: 140), stick.heightAnchor.constraint(equalToConstant: 140)
        ])
    }

    // MARK: - Present: the room is shown to you (Rundown/Presentation.swift)

    private func setupPresentButton() {
        var c = UIButton.Configuration.filled()
        c.title = "Guided tour"; c.image = UIImage(systemName: "play.fill"); c.imagePadding = 8
        c.baseBackgroundColor = RouteLayer.routeColor; c.baseForegroundColor = .white; c.cornerStyle = .capsule
        c.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20)
        presentButton.configuration = c
        presentButton.accessibilityHint = "The robot walks you through this room"
        presentButton.addAction(UIAction { [weak self] _ in self?.present() }, for: .touchUpInside)
        presentButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(presentButton)
        NSLayoutConstraint.activate([
            presentButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            presentButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
        ])
        c.title = "Watch the plan"; c.image = UIImage(systemName: "figure.walk.motion")
        c.baseBackgroundColor = UIColor.black.withAlphaComponent(0.7)
        planButton.configuration = c
        planButton.accessibilityHint = "Get the source out, seen from inside the room"
        planButton.addAction(UIAction { [weak self] _ in self?.openPlan() }, for: .touchUpInside)
        planButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(planButton)
        NSLayoutConstraint.activate([
            planButton.trailingAnchor.constraint(equalTo: presentButton.trailingAnchor),
            planButton.bottomAnchor.constraint(equalTo: presentButton.topAnchor, constant: -12),
        ])
        c.title = "Practice a job"; c.image = UIImage(systemName: "graduationcap.fill")
        practiceButton.configuration = c
        practiceButton.accessibilityHint = "The robot gives you a job in this room and goes over how you did"
        practiceButton.addAction(UIAction { [weak self] _ in self?.openTraining() }, for: .touchUpInside)
        practiceButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(practiceButton)
        NSLayoutConstraint.activate([
            practiceButton.trailingAnchor.constraint(equalTo: presentButton.trailingAnchor),
            practiceButton.bottomAnchor.constraint(equalTo: planButton.topAnchor, constant: -12),
        ])
        // The alarm: a red edge around the whole screen, and a buzz
        alarmFrame.frame = view.bounds
        alarmFrame.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        alarmFrame.isUserInteractionEnabled = false
        alarmFrame.layer.borderColor = UIColor.systemRed.cgColor
        alarmFrame.layer.borderWidth = 10
        alarmFrame.alpha = 0
        view.addSubview(alarmFrame)
    }

    private func present() {
        guard presenter == nil, trainer == nil, let solidRoom, presentButton.isEnabled else { return }
        presentButton.isEnabled = false
        measure?.setOn(false); equipment?.deselect()
        let folder = scan.url
        Task { [weak self] in
            // Reading the scan takes a moment, so it's done off the main thread
            let read = await Task.detached(priority: .userInitiated) { (try? FactInputs.load(from: folder)).map { ($0, Presentation.steps($0)) } }.value
            guard let self else { return }
            self.presentButton.isEnabled = true
            guard self.view.window != nil else { return }
            guard let (inputs, steps) = read, let floor = inputs.heat ?? RoomAnswers.plainFloor(inputs.floorOutlines) else { self.showNote("Couldn't read this scan's files."); return }
            let peak = SurveyLayer.loadOrCreate(scan: self.scan, room: self.room).map(SurveyLayer.peakDoseRate) ?? 0
            let new = PresentationPlayer(steps: steps, inputs: inputs, room: self.room, floor: floor, peak: inputs.heat == nil ? 0 : peak, solid: solidRoom, floorY: self.floorY,
                                         position: self.position, yaw: self.yaw, pitch: self.pitch)
            new.onClose = { [weak self] in self?.endPresentation() }
            new.onDetails = { [weak self] in
                guard let self else { return }
                self.present(UINavigationController(rootViewController: FactSheetViewController(scan: self.scan)), animated: true)
            }
            self.presenter = new
            self.camera.camera.fieldOfViewInDegrees = 80                    // a bit wider: the thing and the robot both fit
            self.showForPresentation(true)
            new.card.translatesAutoresizingMaskIntoConstraints = false
            self.view.addSubview(new.card)
            let g = self.view.safeAreaLayoutGuide, width = new.card.widthAnchor.constraint(equalTo: g.widthAnchor, constant: -24)
            width.priority = .init(999)
            NSLayoutConstraint.activate([new.card.centerXAnchor.constraint(equalTo: g.centerXAnchor), width, new.card.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
                                         new.card.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -8)])
            new.card.start()
        }
    }

    private func endPresentation() {
        presenter?.end()
        presenter = nil
        camera.camera.fieldOfViewInDegrees = 70
        showForPresentation(false)
        updateEquipmentBlockers()
    }

    /// Only the room, the robot, the card and the SIMULATED dose
    private func showForPresentation(_ on: Bool) {
        stick.isHidden = on; layerStack.isHidden = on
        tapMarker.isEnabled = false
        navigationItem.rightBarButtonItems?.forEach { $0.isHidden = on }
        updateDoseLabel()
        for (name, entity) in layerEntities { entity.isEnabled = on ? name != "Tags" : layerOn[name] ?? true }
    }

    /// Only now: a 3D view that's added while the screen is still sliding in may stop drawing (seen in the simulator)
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard arView.superview !== view else { return }
        arView.frame = view.bounds
        arView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(arView, at: 0)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if presentedViewController == nil { closePlan(); closeTraining() }
        if presentedViewController == nil, presenter != nil { endPresentation() }     // left the room: the voice stops too
    }

    /// The Workspace gets its 3D view back, without anything of ours in it
    func giveBack() {
        guard borrowed else { return }
        updateSubscription = nil
        if let sceneAnchor { arView.scene.removeAnchor(sceneAnchor) }
        for g in ours { arView.removeGestureRecognizer(g) }
    }

    // MARK: - Watch the plan from inside (Planning/PlanPlayer.swift, the same one as in Workspace)

    private func openPlan() {
        guard player == nil, presenter == nil, trainer == nil else { return }
        let route = try? SurveyFiles.readJSON(RouteFile.self, from: scan.url.appendingPathComponent("route.json"))
        let tags = TagStore.load(from: scan.url.appendingPathComponent("tags.json"))
        func job(_ door: SIMD2<Float>) -> PlanPlayer? {
            PlanPlayer.open(scan: scan.url, tags: tags, equipment: equipment?.items ?? [], floorY: floorY, door: door, keeps: !scan.isClosed)
        }
        // A real door first, like in Workspace: a quick route can start anywhere
        guard let solidRoom, heatGrid != nil,
              let new = doorIn.flatMap(job) ?? job(route.flatMap { $0.points.first.map { SIMD2($0[0], $0[2]) } } ?? firstReading ?? position) else {
            showNote("The app can't plan this here: it needs radiation readings, and a way to walk to the hot spot."); return
        }
        measure?.setOn(false); equipment?.deselect()
        player = new
        doseBefore = doseTaken; doseTaken = 0; alarm = DoseAlarm()
        new.onClose = { [weak self] in self?.closePlan() }
        solidRoom.addChild(new.stageRoot)
        // The crew waits at the way in: right where you are, or behind a wall. Stand where you can see them
        if let spots, let heatGrid, let layout {
            let tour = TourGuide(spots: spots, grid: RouteGrid(heat: heatGrid, room: layout))
            watchFrom = tour
            if simd_distance(position, new.wayIn) < 1.5 || !tour.sees(position, new.wayIn, height: 0.9),
               let spot = tour.lookout(on: new.wayIn, places: new.places, from: position) { position = spot }
        }
        let see = new.wayIn - position
        if simd_length(see) > 0.5 { yaw = atan2(-see.x, -see.y); pitch = -0.2 }
        updateCamera()
        showOnly("Heat map", "Route", "Tags", hidden: true)
        for item in [measureItem, addItem] { item?.isHidden = true }        // a tap on the floor belongs to the plan now
        new.card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(new.card)
        let g = view.safeAreaLayoutGuide, width = new.card.widthAnchor.constraint(equalTo: g.widthAnchor, constant: -24)
        width.priority = .init(999)
        stickLow?.isActive = false
        NSLayoutConstraint.activate([new.card.centerXAnchor.constraint(equalTo: g.centerXAnchor), width, new.card.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
                                     new.card.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -8), new.card.topAnchor.constraint(greaterThanOrEqualTo: g.topAnchor, constant: 60),
                                     stick.bottomAnchor.constraint(equalTo: new.card.topAnchor, constant: -10)])
        view.bringSubviewToFront(stick)
        updateDoseLabel()
    }

    private func closePlan() {
        guard let old = player else { return }
        player = nil
        old.card.removeFromSuperview()                                      // its constraints go with it
        old.stageRoot.removeFromParent()
        stickLow?.isActive = true
        doseTaken = doseBefore; alarm = DoseAlarm()
        showOnly("Heat map", "Route", "Tags", hidden: false)
        for item in [measureItem, addItem] { item?.isHidden = false }
        updateDoseLabel()
    }

    // MARK: - Practice a job (Rundown/Training.swift)

    private func openTraining() {
        guard trainer == nil, player == nil, presenter == nil, let solidRoom, practiceButton.isEnabled else { return }
        practiceButton.isEnabled = false
        measure?.setOn(false); equipment?.deselect()
        let folder = scan.url, machines = equipment?.items ?? []
        Task { [weak self] in
            // Reading the scan and trying the ways takes a moment, so it's done off the main thread
            let read = await Task.detached(priority: .userInitiated) { () -> (FactInputs, RoomLayout, TrainingJob)? in
                guard let f = try? FactInputs.load(from: folder) else { return nil }
                let room = f.layout.avoiding(f.tags).avoiding(machines)
                return TrainingJob.make(f, room: room, speed: Self.walkSpeed).map { (f, room, $0) }
            }.value
            guard let self else { return }
            self.practiceButton.isEnabled = true
            guard self.view.window != nil, self.player == nil, self.presenter == nil else { return }
            guard let (inputs, room, job) = read, let floor = inputs.heat else {
                self.showNote("There's no job to practice here: it needs radiation readings, and an object a few steps from the way in."); return
            }
            let peak = SurveyLayer.loadOrCreate(scan: self.scan, room: self.room).map(SurveyLayer.peakDoseRate) ?? 0
            let new = TrainingPlayer(job: job, inputs: inputs, floor: floor, room: room, peak: peak, solid: solidRoom, floorY: self.floorY, captured: self.room)
            self.trainer = new
            self.doseBefore = self.doseTaken
            self.tapMarker.isEnabled = false
            self.showOnly("Heat map", "Route", "Tags", hidden: true)
            for item in [self.measureItem, self.addItem] { item?.isHidden = true }
            new.onClose = { [weak self] in self?.closeTraining() }
            new.onStage = { [weak self] in self?.trainingMoved(to: $0) }
            new.card.translatesAutoresizingMaskIntoConstraints = false
            self.view.addSubview(new.card)
            let g = self.view.safeAreaLayoutGuide, width = new.card.widthAnchor.constraint(equalTo: g.widthAnchor, constant: -24)
            width.priority = .init(999)
            self.stickLow?.isActive = false
            NSLayoutConstraint.activate([new.card.centerXAnchor.constraint(equalTo: g.centerXAnchor), width, new.card.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
                                         new.card.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -8), new.card.topAnchor.constraint(greaterThanOrEqualTo: g.topAnchor, constant: 60),
                                         self.stick.bottomAnchor.constraint(equalTo: new.card.topAnchor, constant: -10)])
            self.view.bringSubviewToFront(self.stick)
            new.start()
        }
    }

    private func trainingMoved(to stage: TrainingPlayer.Stage) {
        guard let trainer else { return }
        stick.isHidden = stage != .run
        doseLabel.isHidden = stage != .run                                  // the review compares; a number still running would only distract
        if stage == .brief || stage == .run {
            position = trainer.job.start
            (yaw, pitch) = stage == .brief ? trainer.briefingLook : (trainer.firstLook, -0.1)
            autoStep = 0
            doseTaken = 0; alarm = DoseAlarm()
            updateEquipmentBlockers()
            updateCamera()
        }
        updateDoseLabel()
    }

    private func closeTraining() {
        guard let old = trainer else { return }
        trainer = nil
        old.end()                                                           // the card's constraints go with it
        stickLow?.isActive = true
        stick.isHidden = false; doseLabel.isHidden = false
        doseTaken = doseBefore; alarm = DoseAlarm()
        showOnly("Heat map", "Route", "Tags", hidden: false)
        for item in [measureItem, addItem] { item?.isHidden = false }
        updateDoseLabel()
    }

    /// Just inside the door closest to where the scan began, like the route in Workspace
    private var doorIn: SIMD2<Float>? {
        guard let heatGrid, let layout, let firstReading else { return nil }
        return RouteGrid(heat: heatGrid, room: layout.avoiding(TagStore.load(from: scan.url.appendingPathComponent("tags.json"))).avoiding(EquipmentStore.load(scanFolder: scan.url))).doorIn(layout, near: firstReading)
    }

    /// The plan brings its own floor colors, so the room's layers step aside
    private func showOnly(_ names: String..., hidden: Bool) {
        layerStack.isHidden = hidden
        for name in names { layerEntities[name]?.isEnabled = hidden ? false : layerOn[name] ?? true }
    }

    /// The look-around drag ignores touches that start on the stick
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !(touch.view?.isDescendant(of: stick) ?? false)
    }

    /// Stick up = walk forward (the way the camera faces), sideways = strafe. Collision decides where we end up.
    /// While a plan plays and you just watch: if a wall or a shelf hides whoever is busy, you're put where you can see them, like a cut in a film.
    /// Never while you walk or look around yourself
    private func keepInSight(_ dt: TimeInterval) {
        stillFor = stick.value == .zero ? stillFor + dt : 0
        guard follows, stillFor > 2, !isCutting, let player, player.pace > 0, let busy = player.busyAt, let tour = watchFrom else { hiddenFor = 0; return }
        hiddenFor = tour.sees(position, busy, height: 0.9) ? 0 : hiddenFor + dt
        guard hiddenFor > 0.5 else { return }
        hiddenFor = -2                                                      // not again right away
        guard let spot = tour.lookout(on: busy, places: player.places, from: position), simd_distance(spot, position) > 0.5 else { return }
        isCutting = true
        let dark = UIView(frame: view.bounds)
        dark.backgroundColor = .black; dark.alpha = 0; dark.isUserInteractionEnabled = false
        view.insertSubview(dark, aboveSubview: arView)
        UIView.animate(withDuration: 0.18, animations: { dark.alpha = 1 }) { _ in
            self.position = spot
            let d = (self.player?.busyAt ?? busy) - spot
            (self.yaw, self.pitch) = (atan2(-d.x, -d.y), -0.25)
            self.updateCamera()
            UIView.animate(withDuration: 0.25, animations: { dark.alpha = 0 }) { _ in dark.removeFromSuperview(); self.isCutting = false }
        }
    }

    private func tick(_ dt: TimeInterval) {
        // One card at the bottom at a time, also with very large text
        let busy = player != nil || presenter != nil || trainer != nil || equipment?.isCardShown == true || measure?.isOn == true
        if presentButton.isHidden != busy { presentButton.isHidden = busy; planButton.isHidden = busy; practiceButton.isHidden = busy }
        faceTagLabels()
        accrueDose(dt)
        shareWhereIAm()
        if let presenter {
            presenter.tick(Float(dt), in: arView)
            (position, yaw, pitch) = (presenter.position, presenter.yaw, presenter.pitch)
            updateCamera()
            return
        }
        trainer?.tick(dt, at: position, eye: SIMD3(position.x, floorY + Self.eyeHeight, position.y), rate: rateHere, in: arView)
        if let trainer, trainer.stage != .run { return }                    // the trainer has the word: you look, you don't walk
        #if DEBUG
        // To film a whole run in the simulator: AUTO_WALK=1 in the environment walks the app's way, through the same collision as your thumb
        if let trainer, ProcessInfo.processInfo.environment["AUTO_WALK"] != nil {
            let way = trainer.job.way, near: Float = 0.35
            while autoStep < way.count - 1, simd_distance(way[autoStep], position) < near, trainer.run.phase != .goingIn || !trainer.job.canCheck(from: way[autoStep]) { autoStep += 1 }
            let to = way[autoStep] - position, goal = atan2(-to.x, -to.y)
            if simd_length(to) > 0.05 {
                yaw += atan2(sin(goal - yaw), cos(goal - yaw)) * Float(min(dt * 5, 1)); pitch = -0.15
                position = RoomLayout.walk(from: position, by: simd_normalize(to) * Self.walkSpeed * Float(min(dt, 0.1)), blockers: blockers)
                updateCamera()
            }
        }
        #endif
        player?.stage.you = position
        player?.tick(eye: arView.cameraTransform.translation)
        if let player, player.pace == 0 { follows = true }                   // every Play starts by following again
        if follows, let busy = player?.busyAt, simd_distance(busy, position) > 0.8 {
            let d = busy - position, goal = atan2(-d.x, -d.y), ease: Float = UIAccessibility.isReduceMotionEnabled ? 1 : 1 - exp(-2.5 * Float(min(dt, 0.1)))
            yaw += atan2(sin(goal - yaw), cos(goal - yaw)) * ease
            pitch += (-0.25 - pitch) * ease
            updateCamera()
        }
        keepInSight(dt)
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

    // MARK: - W3: Workspace layers inside the room (heat map on the floor, route line, tag pins, dosimeter)

    private func setupLayers(in solid: Entity) {
        // Which layers were on when the plan was last saved in Workspace (read only; Walkthrough doesn't write plan.json)
        if let data = try? Data(contentsOf: scan.url.appendingPathComponent("plan.json")),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let saved = json["layers"] as? [String: Bool] {
            for (toggle, key) in [("Heat map", "heatmap"), ("Route", "route"), ("Tags", "tags")] { if let on = saved[key] { layerOn[toggle] = on } }
        }
        let survey = SurveyLayer.loadOrCreate(scan: scan, room: room)
        // Heat map: tiles lying on the floor (not a flat overlay: the walls are solid, so it can't show through them)
        if let survey, let heat = HeatMapProvider.layer(scan: scan, room: room, survey: survey) {
            solid.addChild(heat)
            layerEntities["Heat map"] = heat
            heatGrid = try? SurveyFiles.readJSON(HeatMapGrid.self, from: scan.url.appendingPathComponent("heatmap.json"))
        }
        spots = heatGrid.map { GuideSpots(room: layout, floor: $0, peak: survey.map(SurveyLayer.peakDoseRate) ?? 0) }
        showRoute(in: solid)
        showTags(in: solid)
        // In a live room, the Workspace under this screen receives what the others change
        tagsObserver = NotificationCenter.default.addObserver(forName: .livePlanChanged, object: nil, queue: .main) { [weak self, weak solid] note in
            let what = note.object as? String               // nil = everything
            MainActor.assumeIsolated {
                guard let self, let solid else { return }
                self.equipment?.team = Team.load(near: self.scan.url).colors
                if what == nil || what == "equipment" { self.equipment?.refresh() }
                if what == nil || what == "route" { self.showRoute(in: solid) }
                if what == nil || what == "tags" { self.showTags(in: solid) }
                self.applyLayers()
            }
        }
        setupLayerButtons()
        applyLayers()
        setupDoseLabel(hasSurvey: survey != nil && heatGrid != nil)
    }

    /// The saved route as a line on the floor, an objective flag and the entry marker
    private func showRoute(in solid: Entity) {
        layerEntities["Route"]?.removeFromParent()
        if let route = try? SurveyFiles.readJSON(RouteFile.self, from: scan.url.appendingPathComponent("route.json")) {
            let layer = Entity()
            layer.name = "RouteLayer"
            let y = floorY + 0.05
            let pts = route.points.map { SIMD3<Float>($0[0], y, $0[2]) }
            if let mesh = RouteLayer.tube(pts, radius: 0.035) {
                layer.addChild(ModelEntity(mesh: mesh, materials: [RouteLayer.material(RouteLayer.routeColor)]))
            }
            if route.objective.count == 2 {
                let flag = ModelEntity(mesh: .generateSphere(radius: 0.14), materials: [RouteLayer.material(RouteLayer.routeColor)])
                flag.position = [route.objective[0], floorY + 0.35, route.objective[1]]
                let pole = EquipmentModels.bar([route.objective[0], floorY, route.objective[1]], [route.objective[0], floorY + 0.35, route.objective[1]],
                                               thick: [0.02, 0.02], RouteLayer.routeColor)
                layer.addChild(flag); layer.addChild(pole)
            }
            if route.entry.count == 2 {
                let entry = ModelEntity(mesh: .generateSphere(radius: 0.09), materials: [RouteLayer.material(.white)])
                entry.position = [route.entry[0], floorY + 0.1, route.entry[1]]
                layer.addChild(entry)
            }
            solid.addChild(layer)
            layerEntities["Route"] = layer
        }
    }

    /// Under your name, the others read what you're busy with
    private func showDoing() {
        LiveUI.mark.doing = measure?.isOn == true ? "measuring" : equipment?.isWaitingForTap == true ? "placing equipment"
            : equipment?.selectedName.map { "on the \($0)" } ?? "walking through"
    }

    /// The same pins and labels as Workspace. A live room gets the layer (and its button) even without tags: some may come in.
    private func showTags(in solid: Entity) {
        layerEntities["Tags"]?.removeFromParent()
        let tags = TagStore.load(from: scan.url.appendingPathComponent("tags.json"))
        guard !tags.isEmpty || LiveSession.shared.isLive(in: scan.name) else { return }
        let layer = TagLayer.make(tags, floorY: floorY, team: Team.load(near: scan.url).colors)
        solid.addChild(layer)
        layerEntities["Tags"] = layer
    }

    /// Draws the others in the room with you, and tells them where you stand and look
    private func shareWhereIAm() {
        guard let sceneAnchor else { return }
        guard LiveSession.shared.isLive(in: scan.name) else { sceneAnchor.findEntity(named: LivePeople.layerName)?.removeFromParent(); return }
        let eye = SIMD3<Float>(position.x, floorY + Self.eyeHeight, position.y)
        people.update(in: sceneAnchor, eye: eye, inside: true)
        people.share(eye: eye, look: camera.orientation.act([0, 0, -1]), inside: true, equipment: equipment?.measureBoxes ?? [])
    }

    private func setupLayerButtons() {
        layerStack.axis = .vertical
        layerStack.spacing = 6
        layerStack.alignment = .trailing
        layerStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(layerStack)
        for name in ["Heat map", "Route", "Tags"] where layerEntities[name] != nil {
            let b = UIButton(type: .system)
            b.accessibilityLabel = name
            b.setContentCompressionResistancePriority(.required, for: .horizontal)   // the dose text wraps, not the button names
            b.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.layerOn[name] = !(self.layerOn[name] ?? true)
                self.applyLayers()
            }, for: .touchUpInside)
            layerStack.addArrangedSubview(b)
        }
        NSLayoutConstraint.activate([
            layerStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            layerStack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
        ])
    }

    private func applyLayers() {
        for (name, entity) in layerEntities { entity.isEnabled = layerOn[name] ?? true }
        for case let b as UIButton in layerStack.arrangedSubviews {
            let name = b.accessibilityLabel ?? ""
            let on = layerOn[name] ?? true
            var config = on ? UIButton.Configuration.filled() : UIButton.Configuration.tinted()
            config.title = name
            config.baseBackgroundColor = UIColor.black.withAlphaComponent(on ? 0.7 : 0.5)
            config.baseForegroundColor = on ? .white : UIColor.white.withAlphaComponent(0.5)
            config.cornerStyle = .capsule
            config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = .systemFont(ofSize: 12, weight: .semibold); return a }
            b.configuration = config
        }
    }

    /// Tag labels turn to face you, like in Workspace
    private func faceTagLabels() {
        if let sceneAnchor { TagLayer.face(in: sceneAnchor, camera: SIMD3(position.x, floorY + Self.eyeHeight, position.y)) }
    }

    // The dosimeter: dose rate at your feet from the heat map estimate, and what you'd have taken by standing/walking here.
    // SIMULATED, like everything radiation in the app.

    private func setupDoseLabel(hasSurvey: Bool) {
        guard hasSurvey else { return }
        doseLabel.numberOfLines = 0
        doseLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        doseLabel.textColor = .white
        doseLabel.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        doseLabel.layer.cornerRadius = 10
        doseLabel.clipsToBounds = true
        doseLabel.isUserInteractionEnabled = true
        doseLabel.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(resetDose)))
        doseLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(doseLabel)
        NSLayoutConstraint.activate([
            doseLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            doseLabel.leadingAnchor.constraint(equalTo: coordLabel.leadingAnchor),
            doseLabel.trailingAnchor.constraint(lessThanOrEqualTo: layerStack.leadingAnchor, constant: -8),
        ])
        updateDoseLabel()
    }

    @objc private func resetDose() { guard trainer == nil else { return }; doseTaken = 0; alarm = DoseAlarm(); updateDoseLabel() }

    /// Estimated dose rate (µSv/h) at a floor spot, nil outside the heat map's room cells
    private func doseRate(at p: SIMD2<Float>) -> Double? {
        guard let g = heatGrid else { return nil }
        let col = Int(((p.x - g.originX) / g.resolution).rounded(.down)), row = Int(((p.y - g.originZ) / g.resolution).rounded(.down))
        guard col >= 0, col < g.width, row >= 0, row < g.height, g.inside[row * g.width + col] else { return nil }
        return Double(g.values[row * g.width + col])
    }

    private var limit: Double { player?.limit ?? RouterSettings().doseLimitMicroSv }
    private var rateHere: Double { player?.stage.doseRate(at: position) ?? (doseRate(at: position) ?? 0) * (trainer?.job.scale ?? 1) }

    private func accrueDose(_ dt: TimeInterval) {
        guard heatGrid != nil else { return }
        if let trainer, trainer.stage != .run || trainer.run.path.isEmpty { alarm = DoseAlarm(); updateDoseLabel(); return }       // the clock starts with your first step
        // While a plan plays, time runs at its speed and the source is the one being carried
        doseTaken += rateHere * min(dt, 0.1) * (player?.pace ?? 1) / 3600
        updateDoseLabel()
        guard presenter == nil, player == nil || player!.pace > 0 else { alarm = DoseAlarm(); return }       // a plan that isn't playing: no time passes
        let hot = rateHere > DoseWords.high                                  // always the same level, not the floor color: that only compares places in this room
        if alarm.update(taken: doseTaken, limit: limit, onHotFloor: hot, seconds: dt) {
            haptic.notificationOccurred(alarm.level == .over ? .error : .warning)
            if alarm.level != .close { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }       // longer than the tap above
            if alarm.level.rawValue > DoseAlarm.Level.close.rawValue { alarmFrame.alpha = 1; UIView.animate(withDuration: 0.9) { self.alarmFrame.alpha = 0 } }
        }
    }

    private func updateDoseLabel() {
        guard heatGrid != nil else { return }
        let known = player != nil || doseRate(at: position) != nil
        let rateText = !known ? "outside the map" : (rateHere >= 10 ? DoseWords.whole(rateHere) : String(format: "%.1f", rateHere)) + "\u{00A0}µSv/h, " + DoseWords.level(rateHere)
        if presenter != nil { doseLabel.text = "SIMULATED \(rateText)"; return }
        let taken = (doseTaken >= 10 ? DoseWords.whole(doseTaken) : String(format: doseTaken >= 1 ? "%.1f" : "%.3f", doseTaken)) + " of \(DoseWords.whole(limit)) µSv"
        // One line about where you are, one about what it means for you
        let left = known ? DoseAlarm.secondsLeft(taken: doseTaken, limit: limit, rate: rateHere) : nil
        let means: String
        switch alarm.level {
        case .over: means = "OVER YOUR LIMIT: leave"
        case .hot: means = "HIGH RADIATION" + (left.map { ": limit in \(DoseAlarm.words($0))" } ?? "")
        default: means = left.map { "Limit in \(DoseAlarm.words($0)) if you stay" } ?? "Nothing measurable here"
        }
        doseLabel.backgroundColor = alarm.level.rawValue >= DoseAlarm.Level.hot.rawValue ? UIColor.systemRed.withAlphaComponent(0.9) : UIColor.black.withAlphaComponent(0.6)
        let plays = player.map { $0.pace > 1 ? "\nMade-up source, \(Int($0.pace))x time" : "\nMade-up source" } ?? (trainer != nil ? "\nPractice source" : "")
        doseLabel.text = "SIMULATED \(rateText)\n\(means)\nYou got \(taken)\(plays)"
    }

    // MARK: - Tap a spot: see the scan photo that looked at it

    /// Placed machines block walking. If you're standing inside one (it was just placed on you), it doesn't, so you can step out.
    private func updateEquipmentBlockers() {
        guard let equipment else { blockers = roomBlockers; return }
        let solid = equipment.footprints.filter { !$0.contains(position, margin: RoomLayout.walkerRadius) }
        blockers = roomBlockers + solid.flatMap { $0.edges }
    }

    @objc private func handleTap(_ g: UITapGestureRecognizer) {
        guard presenter == nil, trainer == nil else { return }
        let point = g.location(in: arView)
        if let player {                                                     // the card may be asking where something goes
            let ray = arView.ray(through: point)
            player.tapped(ray.flatMap { r in r.direction.y < -1e-3 ? { let p = r.origin + r.direction * ((self.floorY - r.origin.y) / r.direction.y); return SIMD2(p.x, p.z) }() : nil })
            return
        }
        // Measure first when it's on (the tap is a measuring point), then equipment, then the scan photo lookup
        if let measure, measure.isOn {
            _ = measure.handleTap(ray: arView.ray(through: point).map { ($0.origin, $0.direction) })
            return
        }
        // A pin, unless a wall or an object is in front of it
        if equipment?.isWaitingForTap != true, let sceneAnchor {
            let eye = arView.cameraTransform.translation
            let clear = arView.hitTest(point).first.map { simd_length($0.position - eye) + 0.5 } ?? .infinity
            let found = TagLayer.tapped(point, in: arView, room: sceneAnchor, tags: TagStore.load(from: scan.url.appendingPathComponent("tags.json")), maxDepth: clear)
            if !found.isEmpty {
                tapMarker.isEnabled = false
                TagLayer.choose(found, at: point, on: self) { [weak self] tag in
                    guard let self else { return }
                    self.openTag?(tag.id, self) { [weak self] in self?.showDoing() }
                }
                return
            }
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
        if let ray = arView.ray(through: point), let object = scannedObject(on: ray, near: p),
           showObjectPhoto(object, keyframes: keyframes, eye: eye) { return }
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

    /// The scanned object you tapped, or nil if the tap landed on a wall or the floor.
    /// `p` = the first surface the tap hit: an object only counts if its box starts there, so you can't tap through a wall.
    private func scannedObject(on ray: (origin: SIMD3<Float>, direction: SIMD3<Float>), near p: SIMD3<Float>) -> CapturedRoom.Object? {
        let direction = simd_normalize(ray.direction)
        let tapDistance = simd_length(p - ray.origin)
        var best: (gap: Float, object: CapturedRoom.Object)?
        for object in room.objects {
            guard let t = RayMath.hitBox(origin: ray.origin, direction: direction,
                                         boxToWorld: object.transform, size: object.dimensions) else { continue }
            let gap = abs(t - tapDistance)
            if gap < 0.15, gap < (best?.gap ?? .infinity) { best = (gap, object) }
        }
        return best?.object
    }

    /// Shows the scan photo cropped to one object (the same picture Smart Identify will send to the AI).
    /// false = no usable photo of the whole object, so the caller can fall back to the tapped spot.
    private func showObjectPhoto(_ object: CapturedRoom.Object, keyframes: KeyframeLookup, eye: SIMD3<Float>) -> Bool {
        let t = object.transform.columns.3
        let center = SIMD3<Float>(t.x, t.y, t.z)
        let corners = KeyframeLookup.boxCorners(transform: object.transform, size: object.dimensions)
        guard let match = keyframes.best(for: center, room: layout, viewFrom: eye),
              let rect = keyframes.cropRect(corners: corners, in: match.frame),
              let crop = ScanPhotoViewController.croppedImage(scan: scan, match: match, rect: rect) else { return false }
        showGhost(for: match, target: center, keyframes: keyframes)
        let caption = String(format: "The scan calls this: %@\nScan photo %@ · taken %.1f m away · %.0f s into the scan. Something else may be in front of it.",
                             String(describing: object.category), (match.frame.file as NSString).lastPathComponent,
                             match.distance, match.frame.t)
        let whole = ScanPhotoViewController.markedImage(scan: scan, match: match)
        present(ScanPhotoViewController(image: crop, caption: caption, wholePhoto: whole), animated: true)
        return true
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
        presenter?.lookedAround(yaw: yaw, pitch: pitch)
        follows = false
        updateCamera()
    }

    private func setupCoordLabel() {
        coordLabel.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        coordLabel.textColor = .white
        coordLabel.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        coordLabel.layer.cornerRadius = 8
        coordLabel.clipsToBounds = true
        coordLabel.isHidden = true                            // raw scan coordinates: only useful while building the app
        coordLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(coordLabel)
        NSLayoutConstraint.activate([
            coordLabel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            coordLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12)
        ])
        updateCamera()
    }
}

/// Text with air around it
final class PaddedLabel: UILabel {
    private let inset = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: inset)) }
    override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines n: Int) -> CGRect {
        super.textRect(forBounds: bounds.inset(by: inset), limitedToNumberOfLines: n).inset(by: UIEdgeInsets(top: -inset.top, left: -inset.left, bottom: -inset.bottom, right: -inset.right))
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
    private let wholePhoto: UIImage?        // set when `image` is a crop: adds a button to switch between the two

    init(image: UIImage, caption: String, wholePhoto: UIImage? = nil) {
        self.image = image; self.caption = caption; self.wholePhoto = wholePhoto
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
        if let wholePhoto {
            let toggle = UIButton(type: .system)
            toggle.setTitle("Show whole photo", for: .normal)
            toggle.setContentCompressionResistancePriority(.required, for: .vertical)
            toggle.addAction(UIAction { [image, weak imageView, weak toggle] _ in
                let showWhole = imageView?.image === image
                imageView?.image = showWhole ? wholePhoto : image
                toggle?.setTitle(showWhole ? "Show just the object" : "Show whole photo", for: .normal)
            }, for: .touchUpInside)
            stack.insertArrangedSubview(toggle, at: 2)
        }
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
        return upright(cg, match: match)
    }

    /// Just the part of the photo inside `rect` (raw image pixels), turned upright
    static func croppedImage(scan: ScanFolder, match: KeyframeLookup.Match, rect: CGRect) -> UIImage? {
        let url = scan.url.appendingPathComponent(match.frame.file)
        guard let cg = UIImage(contentsOfFile: url.path)?.cgImage?.cropping(to: rect) else { return nil }
        return upright(cg, match: match)
    }

    private static func upright(_ cg: CGImage, match: KeyframeLookup.Match) -> UIImage {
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
