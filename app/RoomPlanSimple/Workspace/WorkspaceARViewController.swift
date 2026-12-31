/*
Scan-to-Plan addition (not part of the original sample).

Workspace, steps 3-5: show a saved scan as boxes in AR.
  - tap a floor or table to place it (starts at 1:10 scale so a house fits on a table)
  - pinch to scale, twist with two fingers to rotate, drag to move
  - walk around it
Works on phones without LiDAR (plain ARKit plane detection).
*/

import UIKit
import RealityKit
import SwiftUI
import ARKit
import RoomPlan
import Combine
import os

final class WorkspaceARViewController: UIViewController, UIGestureRecognizerDelegate {

    private(set) var scan: ScanFolder                    // changes once: Finish swaps it for the finished version
    private var isLeaving = false                        // another version is about to open: nothing here may save any more
    private let room: CapturedRoom
    // lazy: making this freezes the app for a moment, so it waits until the screen is showing (startAR).
    // automaticallyConfigureSession false: we set the session up ourselves, so RealityKit needn't do it as well.
    private lazy var arView = ARView(frame: .zero, cameraMode: Self.hasAR ? .ar : .nonAR, automaticallyConfigureSession: false)
    /// The Mac runs this same app but has no AR: there the model stands in an empty space and you turn it with the mouse
    static let hasAR = ARWorldTrackingConfiguration.isSupported
    private var orbit: OrbitCamera?                      // only without AR
    private var people: LivePeople?                      // the others, while the room is live (LiveUI.swift)
    private var sharedTags: [Tag] = []                   // the tags as the others know them: what's different gets sent
    private let liveLabel = UILabel()                    // "LIVE with Maria"
    private var arStarted = false
    private var starting: UIStackView?                   // the spinner, until the camera's first picture
    private var openedAt = Date()
    private var lastPlaceCheck = 0.0
    private var surfaceSeen = false
    private var waitingTap: (point: CGPoint, since: Double)?    // tapped before there was a surface: placed there as soon as there is one
    private var heights: [Float] = []                           // the last estimated heights at that point: do they agree?
    private var finder: SurfaceFinder?                          // draws what the phone sees while it looks for a surface
    private var aimHeights: [Float] = []                        // the same, where you aim
    private var aimLostAt = 0.0                                 // since when there's no surface where you aim
    private var hintSince = 0.0
    private static let log = Logger(subsystem: "ScanToPlan", category: "Opening")
    private let dock = WorkspaceDock()                   // the bar, its panels, and everything that sits above it (WorkspaceBar.swift)
    private var hintFade: DispatchWorkItem?
    private let simulatedLabel = UILabel()
    private let finishedLabel = UILabel()                // "Version 1 · finished ...", only on a finished plan
    private let stepButton = UIButton(type: .system)     // top left: Finish, Edit or Restore (ScanFolder.nextStep)
    private lazy var topLabels = UIStackView(arrangedSubviews: [finishedLabel, liveLabel, simulatedLabel])
    // The rundown (RundownView.swift): while it runs, everything else on the screen is put away
    private var rundownCard: RundownCard?
    private var rundownLoading = false
    private var askCard: PlanCard?                       // the questions you can ask (RoomQuestions.swift)
    private var askBox: AskBox?                          // type or say your own question (AskBox.swift)
    private var askTask: Task<Void, Never>?
    private var lastWayOut: (question: String, asked: Date)?
    private var askHintIsOver = false
    private var answerWay: RouteLayer.Animation?
    private var askHint: UIButton?                       // "Ask me", over the robot for a moment
    private var rundownLayers: [String: Bool]?          // replaces the layer toggles meanwhile; the person's own choices aren't touched
    private var routeResultBeforeRundown: RouteResult?
    private var labelBeforePlayer: String?
    private var guide: RoomGuide?                        // the little robot: stands on the menu, and flies into the room for the Rundown or a plan
    private var guideTall: CGFloat = 64                    // and how big they are there
    private var menuTop: CGFloat?                        // the height they stand at on the screen
    private var player: (any RoomPlayer)?                      // "Get the source out" (PlanPlayer.swift): puts everything else away too
    private var underPanel: NSLayoutConstraint?                // training: keeps the card from growing over the team's panel
    private var placedAnchor: AnchorEntity?
    private var survey: SurveyData?
    private var roomContent: Entity?
    private var routeAnimation: RouteLayer.Animation?
    private enum PickMode { case none, start, end }      // a route is two taps: where you start, then where you want to get to
    private var pickMode = PickMode.none
    private var pickedStart: SIMD2<Float>?          // the first tap. Nothing changes until the second one
    private var chosenEntry: SIMD2<Float>?          // (x, z) in the scan frame; nil = the door closest to where the scan began
    private var doorIn: SIMD2<Float>?               // that door, worked out once per opening
    private var chosenObjective: SIMD2<Float>?      // nil = free floor nearest the hottest spot
    private var updateSubscription: Cancellable?
    // Dragging the route
    private var currentPlan: RoutePlan?
    private var currentGrid: RouteGrid?
    private var editedAnchors: [SIMD2<Float>]?          // points the person dragged the route through (nil = the automatic route)
    private var editedObjectiveAnchor = 1
    private var editedFollowsDrawing = false            // true = the route was drawn: follow the drawn line, retrace it on the way back
    private var dragAnchor: Int?                        // which anchor is being dragged right now
    private var lastDragCell: (Int, Int)?
    private var rootGestures: [EntityGestureRecognizer] = []
    private let dragPress = UILongPressGestureRecognizer()
    // Drawing a route with a finger
    private let drawPan = UIPanGestureRecognizer()
    private var drawMode = false
    private var drawStroke: [SIMD2<Float>] = []
    private var tags: [Tag] = []
    private var plannedAreas = Set<String>()                // the red areas (Tag.avoidKey) the current route was planned around
    private lazy var scannedObjects = room.objects.map {
        ScannedObject(id: $0.identifier.uuidString, category: String(describing: $0.category), lowConfidence: false, transform: $0.transform, size: $0.dimensions)
    }
    private var addTagMode = false
    private var toldNotSaved = false, toldDamage = false, tagsDamaged = false
    private weak var tagCard: TagCardModel?                 // the open tag, so the others' changes show up in it
    private var openTagName: String?
    private var wasReconnecting = false
    private var team = Team()                               // everyone's color (team.json)
    private var lastRoute: RouteFile?                       // what route.json says now
    private var routeSent = Date.distantPast
    private var handlesLater: DispatchWorkItem?
    private var labeler: ObjectLabeler = StandInLabeler()   // the swappable part. Your Mac, once Settings knows where it is (MacLabeler.swift)
    private var labelLine: LabelLine?                       // the objects still waiting for a name
    private var labelTask: Task<Void, Never>?               // set while labels are being made
    private var labelError: Error?                          // why the last run stopped early
    // Equipment (shared editor; the same one Walkthrough uses)
    private var equipment: EquipmentEditor?
    private var measure: MeasureTool?
    private var lifeSize = false
    private var roomBounds = BoundingBox()            // at table size
    private var tableTransform: Transform?            // the model's place/turn/size before switching to life size
    /// The layer toggles. Defaults keep the view clean: the raw dots and the walk trail start OFF.
    private var lentTo: WalkthroughViewController?          // it draws in our 3D view right now (devices without AR)
    private var namesLinger = false                         // all names are in, and stay up for a moment
    private var replay: ScanReplay?                         // the way the scan was made: by itself once per room, then from the menu
    private var layerOn: [String: Bool] = ["Room": true, "Heat map": true, "Readings": false, "Walk path": false, "Route": true, "Tags": true, "Names": false, "Equipment": true]
    private let layerNames = ["Room", "Heat map", "Readings", "Walk path", "Route", "Tags", "Names", "Equipment"]
    private static let surveyLayerNames: [String: String] = ["Heat map": "HeatMapLayer", "Readings": "ReadingsLayer",
                                                              "Walk path": "SurveyTrail", "Route": "RouteLayer", "Tags": TagLayer.layerName,
                                                              "Equipment": EquipmentLayer.layerName]

    private let training: Training?                         // set = this screen is only that training (TrainingViewController.swift)

    init(scan: ScanFolder, room: CapturedRoom, training: Training? = nil) {
        self.scan = scan
        self.training = training
        self.room = room
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit { labelTask?.cancel() }          // closing the scan stops asking; finished labels are already saved

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        title = training?.title ?? scan.title
        team = Team.load(near: scan.url)
        if training == nil { setupMenu() }
        view.backgroundColor = .black
        // The camera or a dark background is behind the title, also when the phone is in light mode
        let bar = UINavigationBarAppearance()
        bar.configureWithTransparentBackground()
        bar.titleTextAttributes = [.foregroundColor: UIColor.white]
        navigationItem.standardAppearance = bar
        navigationItem.scrollEdgeAppearance = bar
        navigationItem.compactAppearance = bar

        openedAt = Date()
        showStarting()
        setupTopLabels()
        loadPlanFile()
        setupDock()
        setupEquipment()
        if scan.isClosed { showClosed() } else if LiveSession.shared.isLive(in: scan.name) {
            tags = TagStore.load(from: scan.url.appendingPathComponent("tags.json"))
            goLive()                                         // joined someone's room. No labeling here: the host's device does that
        } else { autoLabel() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Only now, with the spinner on screen, do the slow part. Doing it earlier meant staring at black.
        if let walk = lentTo {                               // back from Walkthrough: the 3D view is ours again
            lentTo = nil
            walk.giveBack()
            arView.scene.anchors.forEach { $0.isEnabled = true }
            arView.gestureRecognizers?.forEach { $0.isEnabled = true }
            arView.frame = view.bounds
            view.insertSubview(arView, at: 0)
        }
        if !arStarted { DispatchQueue.main.async { [weak self] in self?.startAR() } }
    }

    private func showStarting() {
        let spinner = UIActivityIndicatorView(style: .large)
        spinner.color = .white
        spinner.startAnimating()
        let label = UILabel()
        label.text = Self.hasAR ? "Starting the camera…" : "Opening the room…"
        label.textColor = .white
        label.font = .preferredFont(forTextStyle: .body)
        let stack = UIStackView(arrangedSubviews: [spinner, label])
        stack.axis = .vertical
        stack.spacing = 12
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: view.centerXAnchor), stack.centerYAnchor.constraint(equalTo: view.centerYAnchor)])
        starting = stack
    }

    private func startAR() {
        guard !arStarted, view.window != nil else { return }          // already left this screen: the next viewDidAppear tries again
        arStarted = true
        Self.log.info("screen up after \(Date().timeIntervalSince(self.openedAt), format: .fixed(precision: 2)) s")

        // Turn off the fancy rendering effects. The big scan crashed the GPU with
        // "meshShadowCalculateMip: missing Threadgroup Memory binding" (a RealityKit shadow shader),
        // and a planning view doesn't need shadows, blur or environment lighting anyway.
        arView.renderOptions.insert(.disableGroundingShadows)
        arView.renderOptions.insert(.disableMotionBlur)
        arView.renderOptions.insert(.disableDepthOfField)
        arView.renderOptions.insert(.disableAREnvironmentLighting)
        arView.frame = view.bounds
        arView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(arView, at: 0)                             // under the spinner, the bar and the labels
        Self.log.info("AR view made after \(Date().timeIntervalSince(self.openedAt), format: .fixed(precision: 2)) s")
        runSession()

        guard Self.hasAR else {
            arView.environment.background = .color(UIColor(white: 0.12, alpha: 1))
            orbit = OrbitCamera(in: arView)
            setupGestures()
            starting?.removeFromSuperview()
            starting = nil
            place(at: matrix_identity_float4x4, hint: Self.orbitHint)
            Narrator.shared.prepare()
            return
        }

        // Apple's "move your phone" picture. Only until the phone knows where it is (.tracking), not until it has
        // confirmed a whole surface, and it never catches taps: you can place the model while it's still showing.
        let coaching = ARCoachingOverlayView()
        coaching.session = arView.session
        coaching.goal = .tracking
        coaching.activatesAutomatically = true
        coaching.isUserInteractionEnabled = false
        coaching.frame = view.bounds
        coaching.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(coaching, aboveSubview: arView)
        setupGestures()
    }

    private func setupGestures() {
        arView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap(_:))))

        // Press and hold a white handle on the route, then drag, to reshape the route
        dragPress.minimumPressDuration = 0.3
        dragPress.allowableMovement = 30
        dragPress.delegate = self
        dragPress.addTarget(self, action: #selector(handleDragPress(_:)))
        arView.addGestureRecognizer(dragPress)

        // Draw mode: one finger drawing on the floor (the model's own gestures are switched off meanwhile)
        drawPan.maximumNumberOfTouches = 1
        drawPan.delegate = self
        drawPan.addTarget(self, action: #selector(handleDrawPan(_:)))
        arView.addGestureRecognizer(drawPan)

        let watcher = TouchWatcher { [weak self] in self?.guide?.touched() }
        view.addGestureRecognizer(watcher)

        // Every frame: turn the tag labels to face the camera so they read from any side
        updateSubscription = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] _ in
            guard self?.lentTo == nil else { return }
            self?.faceLabels()
            self?.whilePlacing()
            self?.replay?.tick(CACurrentMediaTime())
            self?.shareWhereIAm()
            self?.moveCrew()
            if let glow = self?.roomContent?.findEntity(named: RundownHighlight.name) { RundownHighlight.pulse(glow, time: CACurrentMediaTime()) }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if arStarted { runSession() }
        equipment?.reload()                                  // Walkthrough may have placed or moved something
        showDoing()
    }

    private func runSession() {
        guard Self.hasAR else { return }
        let configuration = ARWorldTrackingConfiguration()
        configuration.planeDetection = [.horizontal]
        arView.session.run(configuration)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        endRundown()
        endPlayer()
        if arStarted, Self.hasAR { arView.session.pause() }
    }

    /// Did, not will: a swipe back that's let go halfway doesn't end the live room
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent { leaveLive() }                // Back. Not when Walkthrough opens on top
    }

    // MARK: - Placing

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard rundownCard == nil else { return }    // the rundown has its own buttons
        if askCard != nil { endAsk(); return }      // a tap outside the questions closes them
        if let player { player.tapped(floorSpot(at: gesture.location(in: arView))); return }
        if dock.openPanel != nil, pickMode == .none, !drawMode { dock.show(nil); return }     // a tap outside the open panel closes it. Not while the Route card waits for a tap
        guard placedAnchor == nil else {            // after placing, touches are scale/rotate/move gestures...
            let point = gesture.location(in: arView)
            if pickMode != .none { pickFloorPoint(at: point) }                            // ...unless picking a start/objective
            else if addTagMode { addTag(at: point) }                                      // ...or adding a tag
            else if let measure, measure.handleTap(ray: roomRay(at: point)) { }            // ...or measuring
            else if equipment?.isWaitingForTap != true, tappedCrew(at: point) { }          // ...or the robot: ask it something
            else if equipment?.isWaitingForTap != true, openTag(at: point) { }             // ...or tapping a pin
            else if let equipment, equipment.handleTap(ray: roomRay(at: point), floor: floorSpot(at: point)) { showDoing() }   // ...or equipment
            else { showDoing() }
            return
        }

        let point = gesture.location(in: arView)
        waitingTap = (point, CACurrentMediaTime())
        heights = []
        placeIfReady()
    }

    /// Only ever on a real surface. From Dec 22 to 27 a tap without one put the model in the air, 1 m away: in front of or
    /// behind the real table, it seemed to slide along when you walked. Now the tap is remembered until the surface is there.
    private func placeIfReady() {
        guard let tap = waitingTap, placedAnchor == nil, case .normal? = arView.session.currentFrame?.camera.trackingState,
              let hit = surface(at: tap.point) else { return }
        if hit.target != .existingPlaneGeometry {                     // only an estimate: wait until 3 in a row agree
            heights = heights.suffix(2) + [hit.worldTransform.columns.3.y]
            guard heights.count == 3, heights.max()! - heights.min()! < 0.02 else { return }
        }
        waitingTap = nil
        place(at: hit.worldTransform, hint: Self.moveHint)      // a fixed point: ARKit keeps shifting its own surfaces a little
    }

    private func place(at transform: simd_float4x4, hint: String) {
        let root = makeRoot()
        let anchor = AnchorEntity(world: transform)
        anchor.addChild(root)
        arView.scene.addAnchor(anchor)
        if Self.hasAR { rootGestures = arView.installGestures([.translation, .rotation, .scale], for: root) }
        orbit?.look(at: roomBounds)

        placedAnchor = anchor
        finder?.remove()
        finder = nil
        simulatedLabel.isHidden = false
        refreshStepButton()
        dock.hasSurvey = survey != nil
        dock.isPlaced = true
        lifeSize = false
        tableTransform = nil
        styleLifeSizeButton()
        applyLayers()
        if LiveSession.shared.isLive(in: scan.name) { showSharedRoute(animate: false) }      // what the others see
        if training != nil {                                          // nothing of the saved plan, not even its path
            startPlayer(practice: true)
            return
        }
        if scan.isClosed { showAgreedRoute(animate: false) }          // the agreed path is what a finished plan is about
        say(labelProblem ?? hint, fades: true)
        replayScan(then: hint)
        tellDamage()
    }

    /// The first time you open this room: how the scan was made, before you do anything with it. After that only when you ask (`again`)
    private func replayScan(then hint: String, again: Bool = false) {
        let seen = UserDefaults.standard.stringArray(forKey: "replayedScans") ?? []
        let made = RoomInfo.load(from: scan.home).copiedFrom ?? scan.name          // a copy is the same scan
        guard again || !seen.contains(made), isOn("Room"), !UIAccessibility.isReduceMotionEnabled, let survey, let roomContent, let new = ScanReplay(survey.readings, in: roomContent, floorY: RoomModelBuilder.floorY(of: room),
              layout: try? RoomLayout.load(from: scan.url.appendingPathComponent("room.json")), photos: (KeyframeLookup.load(scanFolder: scan.url) ?? KeyframeLookup.load(scanFolder: scan.home))?.frames ?? []) else { return }
        if !seen.contains(made) { UserDefaults.standard.set(seen + [made], forKey: "replayedScans") }
        replay = new
        guide?.fly(new)
        roomContent.addChild(new.root)
        say("This is the way the scan was made. Real sites would send a drone or robot." + (again ? "" : " To see it again, use the ••• menu."))
        new.onEnd = { [weak self] in self?.replay = nil; self?.guide?.landed(); if self?.dock.hint?.hasPrefix("This is the way the scan was made") == true { self?.say(self?.labelProblem ?? hint, fades: true) } }
    }

    /// The real surface at a point on the screen: one ARKit has confirmed, else its estimate from what it sees right there.
    /// Not a confirmed surface stretched past its edge: that could be the floor, seen "through" a table.
    private func surface(at point: CGPoint) -> ARRaycastResult? {
        let camera = arView.cameraTransform.translation
        for target in [ARRaycastQuery.Target.existingPlaneGeometry, .estimatedPlane] {
            for hit in arView.raycast(from: point, allowing: target, alignment: .horizontal) {
                let p = hit.worldTransform.columns.3
                // Not the ceiling, and nothing across the room
                if p.y < camera.y, simd_distance(SIMD3(p.x, p.y, p.z), camera) < 6 { return hit }
            }
        }
        return nil
    }

    /// Runs every frame, does something 4 times a second until the model is placed: the hint says what the phone sees now
    private func whilePlacing() {
        guard Self.hasAR, placedAnchor == nil, let state = arView.session.currentFrame?.camera.trackingState else { return }
        if let starting {
            starting.removeFromSuperview()
            self.starting = nil
            Self.log.info("first camera picture after \(Date().timeIntervalSince(self.openedAt), format: .fixed(precision: 2)) s")
            Narrator.shared.prepare()                                 // after the camera, so they don't slow each other down
        }
        let now = CACurrentMediaTime()
        if finder == nil { finder = SurfaceFinder(in: arView); aimLostAt = now; aimHeights = [] }
        // The ring follows the phone every frame. After a tap it stays where you tapped
        let aim = waitingTap?.point ?? CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
        var isTracking = false
        if case .normal = state { isTracking = true }
        let hit = isTracking ? surface(at: aim) : nil, confirmed = hit?.target == .existingPlaneGeometry
        let steady = aimHeights.count == 3 && aimHeights.max()! - aimHeights.min()! < 0.02
        let found: SurfaceState = hit == nil ? .nothing : confirmed || steady ? .ready : .almost
        let eye = arView.cameraTransform
        finder?.aim(at: aim, spot: hit.map { SIMD3($0.worldTransform.columns.3.x, $0.worldTransform.columns.3.y, $0.worldTransform.columns.3.z) },
                    state: found, camera: eye.translation)

        guard now - lastPlaceCheck > 0.25 else { return }
        lastPlaceCheck = now
        aimHeights = hit.map { aimHeights.suffix(2) + [$0.worldTransform.columns.3.y] } ?? []
        if found != .nothing { aimLostAt = now }
        if found == .ready, !surfaceSeen {
            surfaceSeen = true
            Self.log.info("first surface after \(Date().timeIntervalSince(self.openedAt), format: .fixed(precision: 2)) s")
        }
        placeIfReady()
        guard placedAnchor == nil, let frame = arView.session.currentFrame else { return }

        // Only what the model could go on: not the ceiling, nothing across the room
        let patches = frame.anchors.compactMap { $0 as? ARPlaneAnchor }.filter {
            let middle = $0.transform * SIMD4($0.center, 1)
            return $0.alignment == .horizontal && middle.y < eye.translation.y && simd_distance(SIMD3(middle.x, middle.y, middle.z), eye.translation) < 6
        }
        let spots = (frame.rawFeaturePoints?.points ?? []).filter { simd_distance($0, eye.translation) < 6 }
        finder?.show(patches.map(SurfaceFinder.Patch.init))

        let text: String
        switch state {
        case .limited(.insufficientFeatures): text = "Hard to see here. Try more light, or point at something with a pattern or edges."
        case .limited(.excessiveMotion): text = "Move the phone a little slower."
        case .normal:
            let near = spots.filter { arView.project($0).map { hypot($0.x - aim.x, $0.y - aim.y) < 130 } ?? false }.count
            text = SurfaceHint(state: found, pointsNear: near, searching: now - aimLostAt, foundElsewhere: found != .ready && !patches.isEmpty, tapped: waitingTap != nil).text
        default: text = Self.placeHint
        }
        // Long enough to read, except the good news
        if dock.hint != text, now - hintSince > 1.5 || found == .ready { say(text); hintSince = now }
    }

    private func makeRoot() -> ModelEntity {
        let content = RoomModelBuilder.build(from: room)
        let size = content.visualBounds(relativeTo: content.parent)          // only the room: one tag or reading far away can't make it tiny
        // Equipment lives under RoomContent too (scan frame), so it moves and scales with the room
        if let roomContent = content.findEntity(named: "RoomContent") {
            self.roomContent = roomContent
            equipment?.attach(to: roomContent)
            measure?.attach(to: roomContent)
        }

        // Simulated survey readings as colored dots. They go inside "RoomContent" (the entity that holds the
        // walls) so they share the exact same frame as the room.
        if let survey = SurveyLayer.loadOrCreate(scan: scan, room: room),
           let roomContent = content.findEntity(named: "RoomContent") {
            if let heat = HeatMapProvider.layer(scan: scan, room: room, survey: survey) { roomContent.addChild(heat) }
            if let trail = SurveyLayer.makeTrail(survey.readings) { roomContent.addChild(trail) }
            roomContent.addChild(SurveyLayer.makeDots(survey))
            fillLegend(SurveyLayer.legend(for: survey))
            self.survey = survey
            self.roomContent = roomContent
            self.routeAnimation = nil
            // The last route comes back (the button then shows it instead of planning a new one):
            // its start and objective always, and the dragged/drawn shape if it was edited
            lastRoute = try? SurveyFiles.readJSON(RouteFile.self, from: scan.url.appendingPathComponent("route.json"))
            if let saved = lastRoute {
                useShape(of: saved)
                dock.replayButton.label = scan.isClosed ? "Show agreed route" : "Show saved route"
                dock.hasRoute = true
            } else {
                editedAnchors = nil; editedFollowsDrawing = false
            }
            simulatedLabel.text = "  SIMULATED radiation  "
            showLesson()                                      // how many plans are saved
            if let first = survey.readings.first, let grid = RouteLayer.grid(scan: scan, tags: []), let layout = try? RoomLayout.load(from: scan.url.appendingPathComponent("room.json")) {
                doorIn = grid.doorIn(layout, near: SIMD2(first.position.x, first.position.z))
            }
        } else {
            simulatedLabel.text = "  No radiation readings in this scan  "
            dock.hasLegend = false
        }
        // The robot and the tags are there with or without readings: many questions aren't about radiation
        if let roomContent {
            tagsDamaged = FileManager.default.fileExists(atPath: TagStore.damagedCopy(of: scan.url.appendingPathComponent("tags.json")).path)
            tags = TagStore.load(from: scan.url.appendingPathComponent("tags.json"))
            let robot = RoomGuide(floorY: RoomModelBuilder.floorY(of: room), spots: GuideSpots(
                room: try? RoomLayout.load(from: scan.url.appendingPathComponent("room.json")),
                floor: (survey == nil ? nil : try? SurveyFiles.readJSON(HeatMapGrid.self, from: scan.url.appendingPathComponent("heatmap.json")))
                    ?? RoomAnswers.plainFloor(room.floors.map { HeatMapBuilder.footprint(corners: $0.polygonCorners, transform: $0.transform, size: $0.dimensions) }),
                peak: survey.map(SurveyLayer.peakDoseRate) ?? 0))
            roomContent.addChild(robot.root)
            guide = robot
            rebuildTagLayer()
        }

        let root = ModelEntity()
        root.name = "WorkspaceRoot"
        root.addChild(content)
        root.scale = SIMD3<Float>(repeating: 0.1)   // 1:10, a ~10 m house becomes ~1 m wide

        // Gestures need a collision shape to know what was touched: use the room's bounding box
        let bounds = size
        roomBounds = BoundingBox(min: size.min * 0.1, max: size.max * 0.1)
        let shape = ShapeResource.generateBox(size: bounds.extents).offsetBy(translation: bounds.center)
        root.collision = CollisionComponent(shapes: [shape])
        return root
    }

    /// EXPERIMENT: step inside the same room (Walkthrough). Back returns here; nothing here is changed.
    private func walkTapped() {
        // Two of these 3D views at once and the one on top stops drawing (seen in the simulator). Without a camera they can share one
        let walk = WalkthroughViewController(scan: scan, room: room, sharing: Self.hasAR ? nil : arView)
        if !Self.hasAR {
            lentTo = walk
            arView.scene.anchors.forEach { $0.isEnabled = false }
            arView.gestureRecognizers?.forEach { $0.isEnabled = false }
        }
        walk.openTag = { [weak self] id, screen, whenGone in
            guard let self, let tag = self.tags.first(where: { $0.id == id }) else { return }
            self.edit(tag, isNew: false, on: screen, whenGone: whenGone)
        }
        navigationController?.pushViewController(walk, animated: true)
    }

    private func replaceTapped() {
        endRundown()
        endPlayer()
        leaveModes()
        if let anchor = placedAnchor {
            arView.scene.removeAnchor(anchor)
            placedAnchor = nil
        }
        simulatedLabel.isHidden = true
        refreshStepButton()
        routeAnimation?.stop()
        routeAnimation = nil
        dock.canReplay = true                  // it's off while a route is drawing itself, and that was just stopped
        dock.routeResult = nil
        chosenEntry = nil
        chosenObjective = nil
        dock.isPlaced = false
        surfaceSeen = false
        waitingTap = nil
        if Self.hasAR { say(Self.placeHint) } else { place(at: matrix_identity_float4x4, hint: Self.orbitHint) }
    }

    // MARK: - The bar and its panels (WorkspaceBar.swift draws them; here is what each button does)

    private func setupDock() {
        dock.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(dock)
        let g = view.safeAreaLayoutGuide
        let width = dock.widthAnchor.constraint(equalTo: g.widthAnchor, constant: -24)
        width.priority = .init(999)                          // gives way to the 520 limit when the phone is sideways
        NSLayoutConstraint.activate([
            dock.centerXAnchor.constraint(equalTo: g.centerXAnchor),
            width,
            dock.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
            dock.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -8),
            dock.topAnchor.constraint(greaterThanOrEqualTo: topLabels.bottomAnchor, constant: 8),
        ])

        dock.onTap(dock.rundownButton) { [weak self] in self?.rundownTapped() }
        // Route
        dock.onTap(dock.replayButton, stays: true) { [weak self] in self?.suggestRouteTapped() }
        dock.onTap(dock.pickButton, stays: true) { [weak self] in self?.pickTapped() }
        dock.onTap(dock.drawButton, stays: true) { [weak self] in self?.drawTapped() }
        dock.onSource = { [weak self] in self?.startPlayer() }
        dock.onTap(dock.plansButton) { [weak self] in self?.startPlayer() }
        dock.onTap(dock.leadButton) { [weak self] in self?.startLeading() }
        dock.onTap(dock.lessonButton) { [weak self] in self?.lessonTapped() }
        // Tools
        dock.onTap(dock.tagButton) { [weak self] in self?.addTagTapped() }
        dock.onTap(dock.equipmentButton) { [weak self] in self?.equipmentTapped() }
        dock.onTap(dock.measureButton) { [weak self] in self?.measureTapped() }
        dock.onTap(dock.lifeSizeButton) { [weak self] in self?.lifeSizeTapped() }
        dock.onTap(dock.replaceButton) { [weak self] in self?.replaceTapped() }
        for button in [dock.labelsButton, dock.earlyLabelsButton] { dock.onTap(button) { [weak self] in self?.labelsTapped() } }
        for button in [dock.walkButton, dock.earlyWalkButton] { dock.onTap(button) { [weak self] in self?.walkTapped() } }
        dock.onAnyButton = { [weak self] in self?.replay?.end() }        // the room is all there before the button does its work
        dock.onCancelMode = { [weak self] in self?.leaveModes() }

        // Layers
        dock.setLayers(layerNames.map { ($0, layerOn[$0] ?? true) }) { [weak self] name, on in
            guard let self else { return }
            self.layerOn[name] = on
            if name == "Names" { self.rebuildTagLayer() }
            self.applyLayers()
            self.savePlanFile()
        }
    }

    // MARK: - Modes (something is waiting for a tap or a drag on the model)

    /// Turns off whichever mode is on. Every mode starts by calling this, so only one can be on at a time.
    private func leaveModes() {
        replay?.end()
        pickMode = .none
        pickedStart = nil
        roomContent?.findEntity(named: Self.startMark)?.removeFromParent()
        addTagMode = false
        if drawMode { setDrawing(false) }
        measure?.setOn(false)
        if let equipment, equipment.selectedId != nil || equipment.isWaitingForTap { equipment.deselect() }
        showMode()
    }

    /// Tells the person which mode is on: the green card with Cancel above the bar, and its button lit up in the panel
    private func showMode() {
        dock.pickButton.isOn = pickMode != .none
        dock.drawButton.isOn = drawMode
        dock.tagButton.isOn = addTagMode
        dock.measureButton.isOn = measure?.isOn ?? false
        dock.equipmentButton.isOn = equipment?.isWaitingForTap ?? false
        if pickMode == .start { dock.mode = .init(symbol: "flag", title: "1 of 2: Where do you start?", detail: "Tap the floor.") }
        else if pickMode == .end { dock.mode = .init(symbol: "flag.checkered", title: "2 of 2: Where to?", detail: "Tap the floor.") }
        else if drawMode { dock.mode = .init(symbol: "hand.draw", title: "Drawing a route", detail: "Drag your finger across the model's floor: from where you start to where you want to go.") }
        else if addTagMode { dock.mode = .init(symbol: "mappin.and.ellipse", title: "Adding a tag", detail: "Tap an object (or the floor) to drop a pin.") }
        else if measure?.isOn == true { dock.mode = .init(symbol: "ruler", title: "Measuring") }              // its own card says where to tap
        else if equipment?.isWaitingForTap == true { dock.mode = .init(symbol: "shippingbox", title: "Placing equipment") }
        else { dock.mode = nil }
        applyLayers()                                        // the current route hides while you draw or pick, and comes back on Cancel
        replanIfAreasChanged()                               // a label may have come in meanwhile
        showDoing()
    }

    /// Under your name, the others read what you're busy with
    private func showDoing() {
        var doing: String?
        if let openTagName { doing = "on \(openTagName)" }
        else if rundownCard != nil { doing = "in the Rundown" }
        else if player is EquipmentTripPlayer { doing = "checking if a machine gets in" }
        else if player is LeadPlayer { doing = "leading a teammate" }
        else if player != nil { doing = "playing a plan" }
        else if dragAnchor != nil { doing = "moving the route" }
        else if drawMode { doing = "drawing a route" }
        else if pickMode != .none { doing = "picking a route" }
        else if addTagMode { doing = "adding a tag" }
        else if measure?.isOn == true { doing = "measuring" }
        else if equipment?.isWaitingForTap == true { doing = "placing equipment" }
        else if let name = equipment?.selectedName { doing = "on the \(name)" }
        LiveUI.mark.doing = doing
    }

    // MARK: - Hint

    private static let placeHint = "Getting ready… move the phone a little."
    private static let moveHint = "Pinch to scale, twist with two fingers to rotate, drag to move. Walk around it."

    private static let orbitHint = "Drag to turn, scroll or pinch to zoom."

    /// The line of help above the bar. `fades`: it goes away by itself after 10 seconds.
    private func say(_ text: String?, fades: Bool = false) {
        hintFade?.cancel()
        hintFade = nil
        dock.hint = text
        guard fades else { return }
        let hide = DispatchWorkItem { [weak self] in self?.dock.hint = nil }
        hintFade = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: hide)
    }

    // MARK: - The top: Finish on the left, then the labels (which version, SIMULATED)

    private func setupTopLabels() {
        for (label, color) in [(finishedLabel, UIColor.systemBlue), (liveLabel, .black), (simulatedLabel, .systemRed)] {
            label.textColor = .white
            label.backgroundColor = color.withAlphaComponent(0.85)
            label.font = .preferredFont(forTextStyle: .footnote, compatibleWith: UITraitCollection(preferredContentSizeCategory: min(UIApplication.shared.preferredContentSizeCategory, .extraLarge))).withWeight(.bold)
            label.layer.cornerRadius = 8
            label.clipsToBounds = true
            label.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
            label.adjustsFontSizeToFitWidth = true           // next to the Finish button there's less room
            label.minimumScaleFactor = 0.6
            label.isHidden = true
        }
        // Bigger than this and they don't fit side by side: SIMULATED has to be readable, always
        stepButton.maximumContentSizeCategory = .extraExtraLarge
        topLabels.axis = .vertical
        topLabels.spacing = 6
        topLabels.alignment = .center
        liveLabel.isUserInteractionEnabled = true
        liveLabel.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(activityTapped)))
        topLabels.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topLabels)

        var look = UIButton.Configuration.filled()
        look.imagePadding = 6
        look.cornerStyle = .capsule
        look.baseBackgroundColor = .systemBlue
        look.baseForegroundColor = .white
        stepButton.configuration = look
        refreshStepButton()
        stepButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        stepButton.addAction(UIAction { [weak self] _ in self?.stepTapped() }, for: .touchUpInside)
        stepButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stepButton)

        let g = view.safeAreaLayoutGuide
        let centered = topLabels.centerXAnchor.constraint(equalTo: view.centerXAnchor)
        centered.priority = .defaultLow                      // gives way to the Finish button
        NSLayoutConstraint.activate([
            stepButton.topAnchor.constraint(equalTo: g.topAnchor, constant: 8),
            stepButton.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 12),
            stepButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            topLabels.topAnchor.constraint(equalTo: g.topAnchor, constant: 8),
            centered,
            topLabels.leadingAnchor.constraint(greaterThanOrEqualTo: g.leadingAnchor, constant: 8),
            topLabels.leadingAnchor.constraint(greaterThanOrEqualTo: stepButton.trailingAnchor, constant: 8),
            topLabels.trailingAnchor.constraint(lessThanOrEqualTo: g.trailingAnchor, constant: -8),
        ])
    }

    // MARK: - Legend

    private func fillLegend(_ legend: SurveyLayer.Legend) {
        let legendBox = dock.legendBox
        legendBox.subviews.forEach { $0.removeFromSuperview() }

        func label(_ text: String, bold: Bool = false, color: UIColor = .white) -> UILabel {
            let l = UILabel()
            l.text = text
            l.textColor = color
            l.numberOfLines = 0
            l.font = bold ? .preferredFont(forTextStyle: .footnote).withWeight(.bold) : .preferredFont(forTextStyle: .caption1)
            return l
        }
        func row(color: UIColor, text: String, round: Bool = false, line: Bool = false) -> UIStackView {
            let swatch = UIView()
            swatch.backgroundColor = color
            swatch.layer.cornerRadius = round ? 6 : 2
            swatch.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                swatch.widthAnchor.constraint(equalToConstant: line ? 22 : 12),
                swatch.heightAnchor.constraint(equalToConstant: line ? 4 : 12),
            ])
            let holder = UIView()                      // keeps swatches in a fixed-width column
            holder.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(swatch)
            swatch.centerYAnchor.constraint(equalTo: holder.centerYAnchor).isActive = true
            swatch.leadingAnchor.constraint(equalTo: holder.leadingAnchor).isActive = true
            holder.widthAnchor.constraint(equalToConstant: 26).isActive = true
            holder.heightAnchor.constraint(equalToConstant: 14).isActive = true
            let stack = UIStackView(arrangedSubviews: [holder, label(text)])
            stack.spacing = 6
            stack.alignment = .center
            return stack
        }

        var rows: [UIView] = [label("Radiation, SIMULATED", bold: true),
                              label("dose rate estimated from counts", color: UIColor.white.withAlphaComponent(0.7))]
        rows += legend.rows.map { row(color: $0.color, text: $0.text) }
        let peakText = String(format: legend.peakDoseRate >= 10 ? "%.0f" : (legend.peakDoseRate >= 1 ? "%.1f" : "%.2f"), legend.peakDoseRate)
        rows.append(label("The same colors mean the same levels in every room. Orange and red start at DOE's levels (5 and 100 mrem in an hour). Highest reading here: \(peakText) µSv/h. Green is low, not safe.",
                          color: UIColor.white.withAlphaComponent(0.7)))
        rows.append(label("Floor color is an estimate between the readings. Faded floor = far from any reading, less certain.",
                          color: UIColor.white.withAlphaComponent(0.7)))
        rows.append(label("Walk path", bold: true))
        rows.append(row(color: SurveyLayer.trailColor, text: "path the phone walked", line: true))
        rows.append(row(color: SurveyLayer.startColor, text: "survey start", round: true))
        rows.append(row(color: SurveyLayer.endColor, text: "survey end", round: true))
        rows.append(label("Route (Plan, then Route)", bold: true))
        rows.append(row(color: RouteLayer.routeColor, text: "route in and out, least dose", line: true))
        rows.append(row(color: RouteLayer.pulseColor, text: "pulses where it crosses the hottest zone", round: true))
        rows.append(row(color: RouteLayer.routeColor, text: "where the route goes to", round: true))
        rows.append(label("Walls are assumed 10 cm concrete (RoomPlan walls have no thickness), so heat is blocked by walls. Doors are open gaps.",
                          color: UIColor.white.withAlphaComponent(0.7)))

        let stack = UIStackView(arrangedSubviews: rows)
        stack.axis = .vertical
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        legendBox.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: legendBox.topAnchor),
            stack.bottomAnchor.constraint(equalTo: legendBox.bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: legendBox.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: legendBox.trailingAnchor),
        ])
        dock.fillKeyStrip(colors: legend.rows.reversed().map(\.color), highest: peakText)
        dock.hasLegend = true
    }

    // MARK: - plan.json (which layers are on, so a reopened scan looks the way it was left)

    private struct PlanFile: Codable {
        var scan: String
        var layers: [String: Bool]          // keys: room, heatmap, readings, walk_path, route, tags
        var tags = "tags.json"
        var route = "route.json"
        var heatmap = "heatmap.json"
        var equipment: String? = EquipmentStore.fileName     // optional so older plan.json files still load
        var created: String
        var updated: String
    }
    private static let planKeys = ["Room": "room", "Heat map": "heatmap", "Readings": "readings",
                                   "Walk path": "walk_path", "Route": "route", "Tags": "tags", "Names": "names", "Equipment": "equipment"]
    private var planCreated: String?

    private func loadPlanFile() {
        guard let plan = try? SurveyFiles.readJSON(PlanFile.self, from: scan.url.appendingPathComponent("plan.json")) else { return }
        planCreated = plan.created
        for (toggle, key) in Self.planKeys { if let on = plan.layers[key] { layerOn[toggle] = on } }
    }

    private func savePlanFile() {
        guard !scan.isClosed, !isLeaving else { return }                 // layers still switch, but it reopens the way it was agreed
        let now = ISO8601DateFormatter().string(from: Date())
        var layers: [String: Bool] = [:]
        for (toggle, key) in Self.planKeys { layers[key] = layerOn[toggle] ?? true }
        let plan = PlanFile(scan: scan.name, layers: layers, created: planCreated ?? now, updated: now)
        planCreated = plan.created
        do { try SurveyFiles.writeJSON(plan, to: scan.url.appendingPathComponent("plan.json")) }
        catch { couldNotSave(error) }
    }

    /// Said once per opening: after that it's known, and every tap would say it again
    private func couldNotSave(_ error: Error) {
        print("⚠️ Could not save: \(error)")
        guard !toldNotSaved, view.window != nil else { return }
        toldNotSaved = true
        let gone = !FileManager.default.fileExists(atPath: scan.url.appendingPathComponent("room.json").path)
        tell(gone ? "This room's files are gone" : "Your changes aren't being saved",
             gone ? "They were deleted or moved while the room was open. What you change now can't be kept. Go back to My rooms." : "Check that the phone has free storage, then open the room again.")
    }

    /// Files that came in damaged: said once, when the room opens
    private func tellDamage() {
        guard !toldDamage, view.window != nil else { return }
        toldDamage = true
        var lines: [String] = []
        // The damaged file stays in the room, so this is said once for each one, not at every opening
        let kept = TagStore.damagedCopy(of: scan.url.appendingPathComponent("tags.json")), when = (try? FileManager.default.attributesOfItem(atPath: kept.path)[.modificationDate] as? Date).map { "\(Int($0.timeIntervalSince1970))" } ?? ""
        let key = "toldDamaged_" + scan.url.lastPathComponent, isNew = UserDefaults.standard.string(forKey: key) != when
        if tagsDamaged, isNew { UserDefaults.standard.set(when, forKey: key); lines.append("Some tags couldn't be read. The damaged file is kept as tags_damaged.json, and the tags that could be read are still here.") }
        let bad = SurveyFiles.damagedReadings(in: scan.url.appendingPathComponent("readings.csv"))
        if bad > 0 { lines.append("\(bad) radiation \(bad == 1 ? "reading was" : "readings were") damaged and left out.") }
        if hasRouteFile, lastRoute == nil { lines.append("The saved route couldn't be read. Make a new one.") }
        if !lines.isEmpty { tell("Part of this scan is damaged", lines.joined(separator: "\n\n")) }
    }

    private func tell(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        LiveUI.front(of: self).present(alert, animated: true)
    }

    private func isOn(_ layer: String) -> Bool {
        if layer == "Route", drawMode || pickMode != .none { return false }      // making a new route: the old one is out of the way
        return rundownLayers?[layer] ?? layerOn[layer] ?? true
    }

    /// Shows/hides each layer to match the switches in the Layers panel
    private func applyLayers() {
        guard let content = roomContent else { return }
        let layerEntityNames = Set(Self.surveyLayerNames.values)
        for child in content.children {
            if layerEntityNames.contains(child.name) || [PlanStage.name, RoomGuide.name, Self.startMark].contains(child.name) { continue }
            child.isEnabled = isOn("Room")          // everything else in the room content is the scan's boxes
        }
        for (toggle, entityName) in Self.surveyLayerNames {
            content.findEntity(named: entityName)?.isEnabled = isOn(toggle)
        }
        content.findEntity(named: "RouteHandles")?.isEnabled = isOn("Route") && rundownCard == nil
        if let equipment, equipment.isVisible != isOn("Equipment") { equipment.isVisible = isOn("Equipment") }
    }

    // MARK: - Finish, Edit, Restore, versions and copies (the files: PlanVersions.swift)

    private func refreshStepButton() {
        let step = scan.nextStep
        stepButton.configuration?.title = step == .finish ? "Finish" : step == .edit ? "Edit" : "Restore"
        stepButton.configuration?.image = UIImage(systemName: step == .finish ? "lock" : step == .edit ? "pencil" : "arrow.uturn.backward")
        stepButton.configuration?.baseBackgroundColor = step == .restore ? .systemGray : .systemBlue
        // Finish only once the model is placed: people should see what they agree to
        // In someone else's live room, the host finishes: one plan, not one per phone
        stepButton.isHidden = training != nil || rundownCard != nil || askCard != nil || player != nil || LiveSession.shared.role == .guest || (step == .finish && placedAnchor == nil)
    }

    private func stepTapped() {
        switch scan.nextStep {
        case .finish: finishTapped()
        case .edit: switchTo { try ScanLibrary.edit($0) }
        case .restore: Self.confirmRestore(scan, on: self) { [weak self] in self?.switchTo { try ScanLibrary.restore($0) } }
        }
    }

    static func confirmRestore(_ scan: ScanFolder, on screen: UIViewController, then: @escaping () -> Void) {
        let what = scan.finished.map { $0.isDraft ? "this unfinished work" : "version \($0.version)" } ?? "this version"
        let alert = UIAlertController(title: "Go back to \(what)?", message: "You can keep editing from there. If there's unfinished work, it's kept under Versions first, so nothing is lost.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Restore", style: .default) { _ in then() })
        screen.present(alert, animated: true)
    }

    /// Changes which version is open. A fresh screen, so nothing from the old version can linger or save itself.
    private func switchTo(_ change: (ScanFolder) throws -> ScanFolder) {
        endRundown()
        endPlayer()
        leaveModes()
        isLeaving = true
        labelTask?.cancel()
        do {
            let next = try change(scan)
            let room = try ScanLibrary.loadRoom(from: next)
            guard let nav = navigationController else { return }
            leaveLive()
            nav.setViewControllers(nav.viewControllers.filter { !($0 is WorkspaceARViewController) } + [WorkspaceARViewController(scan: next, room: room)], animated: false)
        } catch {
            isLeaving = false
            if !scan.isClosed { labelTask = nil; autoLabel() }
            showProblem("That didn't work", error)
        }
    }

    private func showProblem(_ title: String, _ error: Error) {
        let alert = UIAlertController(title: title, message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    private func setupMenu() {
        // Made anew each time it opens, because what it says depends on whether the room is live
        let together = UIDeferredMenuElement.uncached { [weak self] done in
            guard let self else { done([]); return }
            let live = LiveSession.shared.isLive(in: self.scan.name)
            done([UIAction(title: live ? (LiveSession.shared.role == .host ? "Stop working together" : "Leave the live room") : "Work together",
                           image: UIImage(systemName: live ? "person.2.slash" : "person.2")) { [weak self] _ in live ? self?.leaveLive() : self?.startLive() }])
        }
        let how = UIDeferredMenuElement.uncached { [weak self] done in
            let can = self?.placedAnchor != nil && self?.survey != nil && self?.player == nil && self?.isOn("Room") == true && !UIAccessibility.isReduceMotionEnabled
            done([UIAction(title: "Show how it was scanned", image: UIImage(systemName: "play.circle"), attributes: can ? [] : .disabled) { [weak self] _ in
                guard let self else { return }
                self.endRundown(); self.endAsk(); self.leaveModes(); self.dock.show(nil)
                self.replayScan(then: Self.hasAR ? Self.moveHint : Self.orbitHint, again: true)
            }])
        }
        let menu = UIMenu(children: [
            together,
            how,
            UIAction(title: "Who did what", image: UIImage(systemName: "person.crop.circle.badge.clock")) { [weak self] _ in self?.activityTapped() },
            UIAction(title: "Versions", image: UIImage(systemName: "clock.arrow.circlepath")) { [weak self] _ in self?.showVersions() },
            UIAction(title: "Make a copy", image: UIImage(systemName: "plus.square.on.square")) { [weak self] _ in self?.copyTapped() },
            UIAction(title: "Rename", image: UIImage(systemName: "character.cursor.ibeam")) { [weak self] _ in
                guard let self else { return }
                RoomActions.rename(self.scan, on: self) { [weak self] in self?.title = self?.scan.title }
            },
        ])
        let item = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: menu)
        item.accessibilityLabel = "Room menu"
        navigationItem.rightBarButtonItem = item
    }

    @objc private func activityTapped() { LiveUI.showActivity(scan, on: self) }

    private func showVersions() {
        endRundown()
        let list = VersionsViewController(scan: scan) { [weak self] picked in self?.switchTo { _ in picked } }
        present(UINavigationController(rootViewController: list), animated: true)
    }

    private func copyTapped() {
        do {
            let copy = try ScanLibrary.copy(scan)
            let alert = UIAlertController(title: "Copy made", message: "\"\(copy.title)\" is a room of its own. Changing it doesn't change this one.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Stay here", style: .cancel))
            alert.addAction(UIAlertAction(title: "Open the copy", style: .default) { [weak self] _ in self?.switchTo { _ in copy } })
            present(alert, animated: true)
        } catch { showProblem("Couldn't make a copy", error) }
    }


    private var hasRouteFile: Bool { FileManager.default.fileExists(atPath: scan.url.appendingPathComponent("route.json").path) }

    /// Shows what the team is agreeing to, then closes the plan. A route is optional: marking the room can be the whole job.
    private func finishTapped() {
        leaveModes()
        dock.show(nil)
        guard labelTask == nil else {                        // a name that comes in now could still move the route
            say("Names for the objects are still loading. Finish when they're done.", fades: true)
            return
        }
        // If there's a route, it has to be on screen and planned around every red area, or people would agree to something they can't see
        var routeFits = false
        if hasRouteFile {
            guard isOn("Route") else { say("The Route layer is off. Turn it on in Layers first, so everyone sees the path they agree to.", fades: true); return }
            let areas = Set(tags.filter { $0.blocksRoute }.map(\.avoidKey))
            if routeAnimation == nil || areas != plannedAreas { suggestRouteTapped() }
            routeFits = routeAnimation != nil                // false = no way through; the label above the bar says why
        }
        guard var inputs = try? FactInputs.load(from: scan.url) else { say("Couldn't read this scan's files.", fades: true); return }
        let blocked = hasRouteFile && !routeFits
        if blocked { inputs.route = nil }

        let job = (try? SurveyFiles.readJSON(RetrievalFile.self, from: scan.url.appendingPathComponent(RetrievalFile.name))).map {
            "Get the source out: \($0.people) \($0.people == 1 ? "person" : "people"), most for one person \(DoseWords.whole($0.mostAnyone)) µSv\($0.isOver ? ", ⚠︎ OVER THE LIMIT" : "") (SIMULATED, made-up source)"
                + ($0.others.map { ". \($0.count) other saved \($0.count == 1 ? "plan" : "plans")" } ?? "")
        }
        let alert = UIAlertController(title: "Finish this plan?",
                                      message: (blocked ? "⚠︎ Your saved route doesn't work any more, so it would be left out.\n" : "")
                                        + RoomFacts.agreement(inputs, equipment: equipment?.items.count ?? 0, job: job)
                                        + "\n\nThis version is kept forever. If something turns out wrong, Edit starts the next version.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Keep editing", style: .cancel))
        let pending = tags.filter(\.needsLook)
        if !pending.isEmpty { alert.addAction(UIAlertAction(title: "Check them first", style: .default) { [weak self] _ in self?.review(pending) }) }
        if routeFits { alert.addAction(UIAlertAction(title: "Finish without the route", style: .default) { [weak self] _ in self?.finishPlan(withRoute: false) }) }
        let finish = UIAlertAction(title: blocked ? "Finish without the route" : "Finish", style: .default) { [weak self] _ in self?.finishPlan(withRoute: routeFits) }
        alert.addAction(finish)
        alert.preferredAction = finish
        present(alert, animated: true)
    }

    private func finishPlan(withRoute: Bool) {
        savePlanFile()                                       // which layers are on right now
        do { scan = try ScanLibrary.finish(scan, withRoute: withRoute) }
        catch {
            let alert = UIAlertController(title: "Couldn't finish the plan", message: error.localizedDescription + "\n\nNothing was changed.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
            return
        }
        // The others are told, and keep what they have
        leaveLive(why: "\(LiveSession.shared.myName) finished the plan\(scan.finished.map { " (version \($0.version))" } ?? ""). This is the plan you agreed on.")
        showClosed()
        showAgreedRoute(animate: false)                      // from the finished files, so what you see is what was saved
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let done = UIAlertController(title: "Plan finished", message: "\(scan.finished.map { "Version \($0.version)" } ?? "This version") is kept as it is now. To change something, tap Edit and finish again.", preferredStyle: .alert)
        done.addAction(UIAlertAction(title: "Keep looking", style: .cancel))
        if dock.hasLesson {
            let teach = UIAlertAction(title: "Turn into a training", style: .default) { [weak self] _ in self?.makeTraining() }
            done.addAction(teach)
            done.preferredAction = teach
        }
        done.addAction(UIAlertAction(title: "My rooms", style: .default) { [weak self] _ in self?.navigationController?.popViewController(animated: true) })
        present(done, animated: true)
    }

    /// Everything that could change the plan goes away
    private func showClosed() {
        guard let finished = scan.finished else { return }
        finishedLabel.text = "  \(finished.label)\(scan.nextStep == .restore && !finished.isDraft ? " · older" : "")  "
        finishedLabel.backgroundColor = (scan.nextStep == .edit ? UIColor.systemBlue : .systemGray).withAlphaComponent(0.85)
        finishedLabel.isHidden = false
        refreshStepButton()
        dock.hasRoute = hasRouteFile
        dock.isClosed = true
        showLesson()
        if training != nil { finishedLabel.text = "  TRAINING  "; finishedLabel.backgroundColor = HomeStyle.button; dock.isTraining = true }
        equipment?.isClosed = true
    }

    /// Draws the route exactly as it was saved. Never planned again: a later version of the app might find a different way.
    private func showAgreedRoute(animate: Bool) {
        clearRouteDrawing()
        guard hasRouteFile else { dock.routeResult = nil; return }                 // finished without a route
        guard let saved = try? SurveyFiles.readJSON(RouteFile.self, from: scan.url.appendingPathComponent("route.json")),
              let heat = try? SurveyFiles.readJSON(HeatMapGrid.self, from: scan.url.appendingPathComponent("heatmap.json")) else {
            dock.routeResult = .says("Couldn't read the agreed route.")
            return
        }
        dock.routeResult = nil
        let route = RouteLayer.Animation(path: saved.points.map { SIMD2($0[0], $0[2]) }, objectiveIndex: saved.objectiveIndex,
                                         grid: heat, floorY: RoomModelBuilder.floorY(of: room))
        draw(route, animate: animate) { [weak self] in
            self?.dock.routeResult = RouteLayer.summary(saved)
            self?.dock.replayButton.label = "Replay agreed route"
        }
    }

    // MARK: - Equipment

    private func setupEquipment() {
        let layout = try? RoomLayout.load(from: scan.url.appendingPathComponent("room.json"))
        let editor = EquipmentEditor(scanFolder: scan.url, layout: layout, floorY: RoomModelBuilder.floorY(of: room), host: self, cardStack: dock.cards)
        editor.isVisible = layerOn["Equipment"] ?? true
        // A new machine faces the viewer (snapped to 15 degrees)
        editor.viewerYaw = { [weak self] in
            guard let self, let roomContent = self.roomContent else { return 0 }
            let c2 = self.arView.cameraTransform.matrix.columns.2               // camera looks down its -z axis
            let f = roomContent.convert(direction: -SIMD3(c2.x, c2.y, c2.z), from: nil)
            let yaw = atan2(f.z, -f.x)
            let step = Float.pi / 12
            return (yaw / step).rounded() * step
        }
        editor.onModeChange = { [weak self] in self?.showMode() }
        editor.onTrip = { [weak self] in self?.startTrip($0) }
        editor.team = team.colors
        editor.onShare = { [weak self, scan] old, new in
            LiveUI.shareEquipment(old, new, in: scan)
            // A machine now stands on the route you see: go around it
            guard let self, !self.scan.isClosed, let plan = self.lastRoute, self.routeAnimation != nil, !self.drawMode, self.pickMode == .none, self.dragAnchor == nil,
                  !RoomLayout.machines(on: plan.floorPoints, new).isEmpty else { return }
            self.suggestRouteTapped()
        }
        equipment = editor

        // Measure: tap two points, get the distance (same tool as Walkthrough). Placed equipment can be tapped too.
        let tool = MeasureTool(scanFolder: scan.url, floorY: RoomModelBuilder.floorY(of: room), includeCeiling: false, host: self, cardStack: dock.cards,
                               extraBoxes: { [weak editor] in editor?.measureBoxes ?? [] })
        tool.onToggle = { [weak self] _ in self?.showMode() }
        tool.onPoints = { LiveUI.mark.measure = $0 }
        measure = tool
    }

    private func measureTapped() {
        let start = measure?.isOn != true                    // choosing it again stops it
        leaveModes()
        if start { measure?.setOn(true) }
    }

    private func equipmentTapped() {
        leaveModes()
        equipment?.openCatalog()
    }

    private func styleLifeSizeButton() {
        dock.lifeSizeButton.label = lifeSize ? "Back to table size" : "Life size"
        dock.lifeSizeButton.isOn = lifeSize
    }

    /// Same room, same equipment, scale 1:1 instead of 1:10. The selected machine (or the room's middle) lands on the
    /// spot where the model was placed. NOT lined up with the real room automatically (that needs alignment, stretch X2).
    private func lifeSizeTapped() {
        guard Self.hasAR else { say("Life size needs a phone. Walk goes inside the room here.", fades: true); return }
        guard let anchor = placedAnchor, let root = anchor.children.first(where: { $0.name == "WorkspaceRoot" }) else { return }
        lifeSize.toggle()
        if lifeSize {
            tableTransform = root.transform
            root.scale = SIMD3(repeating: 1)
            // Slide the room so the chosen point sits on the anchor (horizontal only; the floor stays where it was)
            var focus = SIMD3<Float>(0, 0, 0)
            if let roomContent {
                if let id = equipment?.selectedId, let p = equipment?.items.first(where: { $0.id == id }) {
                    focus = roomContent.convert(position: [p.x, RoomModelBuilder.floorY(of: room), p.z], to: anchor)
                } else {
                    focus = roomContent.convert(position: [0, RoomModelBuilder.floorY(of: room), 0], to: anchor)
                    let b = root.visualBounds(relativeTo: anchor)
                    focus = SIMD3(b.center.x, focus.y, b.center.z)
                }
            }
            root.position -= SIMD3(focus.x, 0, focus.z)
            say("LIFE SIZE 1:1. Real equipment size. Not lined up with the real room: for that, use Tools, Place again on the floor and drag. Walk around it.")
        } else {
            if let t = tableTransform { root.transform = t }
            say(Self.moveHint, fades: true)
        }
        styleLifeSizeButton()
    }

    // MARK: - Smart labels (AutoLabel.swift)

    /// Runs when the scan opens: suggests a label for every object that doesn't have a tag yet.
    /// They're saved with the scan, so the next time it opens they're already there.
    private func autoLabel() {
        guard labelTask == nil else { return }
        let saved = TagStore.load(from: scan.url.appendingPathComponent("tags.json"))
        tags = Hazards.marked(saved, objects: scannedObjects)          // hazards named before the app marked them by itself
        if tags != saved { saveTags() }
        labelError = nil
        labeler = MacLink.saved.map { MacLabeler(link: $0) } ?? StandInLabeler()
        let keyframes = KeyframeLookup.load(scanFolder: scan.url)
        let layout = try? RoomLayout.load(from: scan.url.appendingPathComponent("room.json"))
        let all = room.objects.map { [scan] object -> ObjectToLabel in
            let top = object.transform * SIMD4<Float>(0, object.dimensions.y / 2, 0, 1)
            return ObjectToLabel(id: object.identifier.uuidString, category: String(describing: object.category),
                                 pinPosition: SIMD3(top.x, top.y, top.z)) {
                guard let keyframes, let image = ObjectPhoto.crop(of: object, scan: scan, keyframes: keyframes, layout: layout) else { return nil }
                return ObjectPhoto.jpeg(image)
            }
        }
        let todo = AutoLabel.unlabeled(all, existing: doneTags)
        guard !todo.isEmpty else { showLabelsProgress(); return }
        let line = LabelLine(todo)
        labelLine = line
        labelTask = Task { [weak self, labeler] in
            let error = await AutoLabel.run(line: line, labeler: labeler) { new in
                guard let self else { return }
                let before = Set(self.tags.map(\.id))
                self.tags = AutoLabel.adding(new, to: self.tags)
                self.saveTags()
                if let layer = self.roomContent?.findEntity(named: TagLayer.layerName) { TagLayer.pop(self.tags.map(\.id).filter { !before.contains($0) }, in: layer) }
            }
            self?.labelingEnded(error)
        }
        showLabelsProgress()
    }

    /// Why the names stopped coming, in words
    private var labelProblem: String? {
        labelError.flatMap { $0 is CancellationError ? nil : "Labeling stopped. \($0.localizedDescription)" }
    }

    private func labelingEnded(_ error: Error?) {
        labelTask = nil
        labelError = error
        if error == nil, !doneTags.isEmpty { namesDone() }
        if let error {
            print("⚠️ \(labeler.name) stopped: \(error)")
            if let labelProblem, placedAnchor != nil, replay == nil { say(labelProblem, fades: true) }       // else the opening hints say it
        }
        showLabelsProgress()
    }

    /// The whole room has its names: after a moment they shrink back to dots, and only what needs a person is left
    private func namesDone() {
        namesLinger = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self else { return }
            if !self.isOn("Names"), let layer = self.roomContent?.findEntity(named: TagLayer.layerName) { TagLayer.hideNames(in: layer, seconds: 0.6) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
                guard let self else { return }
                self.namesLinger = false
                self.rebuildTagLayer()
            }
            guard self.placedAnchor != nil, !(self.labeler is StandInLabeler) else { return }
            let look = self.tags.filter(\.needsLook), unsure = look.filter(\.isOpenQuestion).count, hazards = look.count - unsure
            let found = [hazards == 0 ? nil : "\(hazards) possible hazard\(hazards == 1 ? "" : "s")", unsure == 0 ? nil : "\(unsure) I'm not sure about"].compactMap { $0 }
            self.say("I looked at \(self.room.objects.count) things. " + (found.isEmpty ? "Nothing flagged" : found.joined(separator: ", ")) + ". I can miss things.", fades: true)
        }
    }

    private var tagLook: TagLayer.Look {
        isOn("Names") || labelTask != nil || namesLinger ? .names : .dots
    }

    /// With a real AI, unanswered test labels don't count: it goes over those objects too
    private var doneTags: [Tag] { labeler is StandInLabeler ? tags : tags.filter { !AutoLabel.isTestLabel($0) } }

    private var unlabeledCount: Int {
        let tagged = Set(doneTags.compactMap(\.anchorObjectId))
        return room.objects.filter { !tagged.contains($0.identifier.uuidString) }.count
    }

    private func showLabelsProgress() {
        guard !scan.isClosed else { return }
        let count = tags.filter(\.needsLook).count
        if labelTask != nil {
            let done = "\(room.objects.count - unlabeledCount)/\(room.objects.count)"
            dock.showLabels("Labeling \(done)", badge: done, color: .systemBlue)
        }
        else if count > 0 { dock.showLabels("Check (\(count))", badge: "\(count)", color: .systemOrange) }       // possible hazards and open questions
        else if unlabeledCount > 0 { dock.showLabels("Labels !", badge: "!", color: .systemRed) }                // some objects have no label
        else { dock.showLabels("Labels ✓", badge: nil, color: .clear) }
    }

    private func labelsTapped() {
        let open = tags.filter(\.needsLook), pending = open.filter { $0.flaggedAs != nil } + open.filter { $0.flaggedAs == nil }     // possible hazards first
        if !pending.isEmpty { review(pending); return }         // works while more are still loading
        guard labelTask == nil else { return }
        let missing = unlabeledCount
        let alert = UIAlertController(title: missing > 0 ? "\(missing) of \(room.objects.count) objects have no label" : "Nothing left to check",
                                      message: (labelError.map { "Labeling stopped: \($0.localizedDescription)\n\n" } ?? "")
                                        + "Start over removes every suggested label, including ones you kept or renamed, and suggests them again. Tags you placed yourself stay.",
                                      preferredStyle: .alert)
        if missing > 0 { alert.addAction(UIAlertAction(title: "Label the rest", style: .default) { [weak self] _ in self?.autoLabel() }) }
        alert.addAction(UIAlertAction(title: "Start over", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.tags.removeAll { $0.source == "ai" }
            self.saveTags()
            self.autoLabel()
        })
        alert.addAction(UIAlertAction(title: "Done", style: .cancel))
        present(alert, animated: true)
    }

    private func review(_ pending: [Tag]) {
        let screen = LabelReviewViewController(scan: scan, room: room, pending: pending) { [weak self] answered in
            guard let self, let i = self.tags.firstIndex(where: { $0.id == answered.id }) else { return }
            self.tags[i] = answered
            self.tags[i].touch()
            self.saveTags()
        }
        present(screen, animated: true)
    }

    // MARK: - Get the source out (the engine: SourceRetrieval.swift; what you see: PlanPlayer.swift)

    /// The way in: the start you set, or the saved route's, or where the drone's readings start
    private var wayIn: SIMD2<Float>? {
        chosenEntry ?? lastRoute?.points.first.map { SIMD2($0[0], $0[2]) } ?? doorIn ?? survey?.readings.first.map { SIMD2($0.position.x, $0.position.z) }
            ?? (room.doors + room.openings + room.floors).first.map { SIMD2($0.transform.columns.3.x, $0.transform.columns.3.z) }
    }

    /// The robot's place on the screen (on top of the menu, on the right) as a place in the room: very close to the camera, and very small
    private func menuSpot() -> Transform? {
        guard let guide, guide.root.scene != nil else { return nil }
        let lead = player as? LeadPlayer                      // training: they stand on its card, bigger while they brief you
        if let under = askCard ?? lead?.card ?? (dock.isHidden ? nil : dock), under.frame.height > 0 { menuTop = menuTop.map { $0 + (under.frame.minY - $0) * 0.2 } ?? under.frame.minY }     // a panel opened: they ride up on it
        guard let menuTop else { return nil }
        guideTall += ((lead?.poppyTall ?? 64) - guideTall) * 0.12
        return guide.menuPlace(in: arView, feet: view.convert(CGPoint(x: view.bounds.maxX - 20 - guideTall / 2, y: menuTop), to: arView), tall: guideTall)
    }

    /// Every frame. While a plan plays, its first person is the robot, so this one is away
    private func moveCrew() {
        if let orbit, view.bounds.height > 0 {
            let card = [rundownCard, askCard, (player as? LeadPlayer)?.card, dock.isHidden ? nil : dock].compactMap { $0 as UIView? }.filter { $0.frame.height > 0 }.map(\.frame.minY).min()
            orbit.keepClear(of: card.map { 1 - Float($0 / view.bounds.height) } ?? 0)
        }
        let eye = arView.cameraTransform.translation
        player?.tick(eye: eye)
        if let underPanel, let lead = player as? LeadPlayer {      // upright, the card stays below the panel. Sideways there's room next to it
            let isNeeded = !lead.panel.isHidden && view.bounds.width < 850
            if underPanel.isActive != isNeeded { underPanel.isActive = isNeeded }
        }
        guard let guide else { return }
        guide.voice = (player as? LeadPlayer)?.voice
        guard player == nil || player is LeadPlayer, let wayIn, let menu = menuSpot() else { guide.root.isEnabled = false; askHint?.isHidden = true; return }
        guide.root.isEnabled = true
        guide.tick(menu: menu, door: wayIn, eye: eye, busy: player != nil || askCard != nil || dock.openPanel != nil || dock.mode != nil || equipment?.isWaitingForTap == true)
        moveAskHint()
    }

    private func tappedCrew(at point: CGPoint) -> Bool {
        guard let guide, guide.root.isEnabled else { return false }
        let camera = arView.cameraTransform, ahead = camera.rotation.act(SIMD3(0, 0, -1))
        let near = guide.body.contains { spot in                             // anywhere from the feet to the helmet, and not behind you
            guard simd_dot(spot - camera.translation, ahead) > 0.01, let p = arView.project(spot) else { return false }
            return hypot(p.x - point.x, p.y - point.y) < 30
        }
        guard near else { return false }
        guide.cheer()
        askTapped()
        return true
    }

    // MARK: - Ask (the questions and answers: RoomQuestions.swift)

    /// "Ask me" over the robot, until you've asked once. With VoiceOver it stays: a robot in the model can't be read out
    private func moveAskHint() {
        guard let menuTop else { return }
        if askHint == nil {
            var c = UIButton.Configuration.filled()
            c.title = "Ask me"
            c.baseBackgroundColor = .white
            c.baseForegroundColor = .black
            c.cornerStyle = .capsule
            c.contentInsets = .init(top: 5, leading: 12, bottom: 5, trailing: 12)
            c.titleTextAttributesTransformer = .init { var a = $0; a.font = .systemFont(ofSize: 14, weight: .semibold); return a }
            let b = UIButton(configuration: c, primaryAction: UIAction { [weak self] _ in self?.askTapped() })
            b.accessibilityLabel = "Ask about this room"
            view.addSubview(b)
            askHint = b
        }
        guard let askHint else { return }
        askHint.isHidden = replay != nil || (askHintIsOver && !UIAccessibility.isVoiceOverRunning) || dock.isHidden || dock.openPanel != nil || dock.mode != nil
        askHint.sizeToFit()
        askHint.center = CGPoint(x: view.bounds.maxX - 52, y: menuTop - 84)
    }

    private func askTapped() {
        guard askCard == nil, rundownCard == nil, !rundownLoading, player == nil, placedAnchor != nil else { return }
        askHintIsOver = true
        leaveModes()
        dock.show(nil)
        dock.isHidden = true
        let card = PlanCard()
        let box = AskBox { [weak self] in self?.askInWords($0) }
        box.names = { [weak self] in Array(Set(self?.tags.map(\.label) ?? [])) }
        askBox = box
        func ask(_ q: RoomQuestion) -> UIView {
            let b = PlanCard.button(q.words) { [weak self] in self?.ask(q) }
            b.contentHorizontalAlignment = .leading
            return b
        }
        /// One list at a time, so there's never a wall of buttons
        func list(_ first: Bool) {
            let shown = first ? RoomQuestion.allCases.prefix(4) : RoomQuestion.allCases.dropFirst(4)
            let other = PlanCard.button(first ? "More questions" : "Back") { [weak card] in if card != nil { list(!first) } }
            other.configuration?.background.backgroundColor = .clear
            card.fill([PlanCard.header("Ask about this room") { [weak self] in self?.endAsk() }, box] + shown.map(ask) + [other])
        }
        list(true)
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)
        let g = view.safeAreaLayoutGuide, width = card.widthAnchor.constraint(equalTo: g.widthAnchor, constant: -24)
        width.priority = .init(999)
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: g.centerXAnchor), width, card.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
            card.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -8), card.topAnchor.constraint(greaterThanOrEqualTo: g.topAnchor, constant: 8),
        ])
        askCard = card
        refreshStepButton()
    }

    /// Typed or said. The Mac picks which answer fits, the app works it out
    private func askInWords(_ question: String) {
        guard let link = MacLink.saved else { askBox?.tell("To ask in your own words, connect your Mac in Settings. The questions below work without it."); return }
        askBox?.tell(labelTask == nil ? "Thinking…" : "Thinking… I'm still naming things, so this can take a bit.", busy: true)
        // What's in the middle now, before the answer comes: the phone moves on
        let pointedAt = object(at: CGPoint(x: arView.bounds.midX, y: arView.bounds.midY))
        // Moved up already now: once the Mac has read the question, the next group would be on its way. If it wasn't about this, nothing is lost
        if let pointedAt, isUnnamed(pointedAt) { labelLine?.moveToFront(pointedAt) }
        askTask = Task { [weak self] in
            do {
                let choice = try await link.choose(for: question)
                if choice.tool == "whatIsThis", let pointedAt, self?.isUnnamed(pointedAt) == true { try await self?.nameNow(pointedAt) }
                guard let self, !Task.isCancelled, self.askCard != nil else { return }
                // "And the one with the least radiation?" is about the way out they just asked for
                let before = self.lastWayOut.flatMap { Date().timeIntervalSince($0.asked) < 180 ? $0.question : nil }
                if ["wayOut", "lowDoseOut"].contains(choice.tool) || before != nil && choice.tool == "bestRoute" { self.lastWayOut = (before.map { $0 + " " + question } ?? question, Date()) }
                self.showAnswer(to: question) { RoomAnswers.answer(choice, to: question, after: before, pointingAt: pointedAt, $0) }
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.askBox?.tell(error.localizedDescription + " The questions below still work.")
            }
        }
    }

    /// The AI hasn't looked at it yet, and nobody named it
    private func isUnnamed(_ id: String) -> Bool { !tags.contains { $0.anchorObjectId == id && !AutoLabel.isTestLabel($0) } }

    /// "What's this?" about something without a name: it goes next, and the answer waits for it
    private func nameNow(_ id: String) async throws {
        guard !scan.isClosed else { return }                // a finished version gets no new names
        askBox?.tell("I haven't looked at that one yet. Let me check…", busy: true)
        if labelTask == nil { autoLabel() }                 // naming had stopped, like when the Mac was off
        labelLine?.moveToFront(id)
        while isUnnamed(id), labelTask != nil { try await Task.sleep(nanoseconds: 200_000_000) }
        if isUnnamed(id), let labelError { throw labelError }
    }

    private func object(at point: CGPoint) -> String? {
        guard let (o, d) = roomRay(at: point) else { return nil }
        return room.objects.compactMap { thing in RayMath.hitBox(origin: o, direction: d, boxToWorld: thing.transform, size: thing.dimensions).map { (t: $0, id: thing.identifier.uuidString) } }
            .min { $0.t < $1.t }?.id
    }

    private func endAsk() {
        askTask?.cancel()
        askTask = nil
        askBox?.stop()
        askBox = nil
        askCard?.removeFromSuperview()
        askCard = nil
        dock.isHidden = false
        refreshStepButton()
    }

    private func ask(_ q: RoomQuestion) { showAnswer(to: q.words) { RoomAnswers.answer(q, $0) } }

    private func showAnswer(to question: String, _ answer: @escaping @Sendable (FactInputs) -> [RundownStep]) {
        guard !rundownLoading else { return }
        loadFacts(answer) { [weak self] steps in
            guard let self, self.askCard != nil else { return }                       // closed meanwhile
            self.endAsk()
            if let steps { self.startRundown(steps, question: question) } else { self.say("Couldn't read this scan's files.", fades: true) }
        }
    }

    /// Reads the saved scan off the main thread (checking every photo against the floor takes a moment)
    private func loadFacts(_ make: @escaping @Sendable (FactInputs) -> [RundownStep], then: @escaping ([RundownStep]?) -> Void) {
        rundownLoading = true
        let folder = scan.url
        Task { [weak self] in
            let steps = await Task.detached(priority: .userInitiated) { (try? FactInputs.load(from: folder)).map(make) }.value
            self?.rundownLoading = false
            then(steps)
        }
    }

    private func startPlayer(practice: Bool = false) {
        guard player == nil, rundownCard == nil, placedAnchor != nil, let door = wayIn, survey != nil else { return }
        func job(_ door: SIMD2<Float>, _ objective: SIMD2<Float>?) -> PlanPlayer? {
            PlanPlayer.open(scan: scan.url, tags: tags, equipment: equipment?.items ?? [], floorY: RoomModelBuilder.floorY(of: room), door: door, objective: objective, keeps: !scan.isClosed, practice: practice)
        }
        // A job starts at a real door and the hottest spot. A quick route can go from anywhere to anywhere, so it only helps when that fails
        guard let new = (practice ? nil : doorIn.flatMap { job($0, nil) }) ?? job(door, chosenObjective) else {
            if practice { say("This training can't be played in this room. Its plan or readings can't be read."); return }
            say("Nobody can walk from the way in to the hottest spot. Tap Plan, Route, and pick a start and end that work. A machine may also be in the way.", fades: true); return
        }
        leaveModes()
        dock.show(nil)
        new.onClose = { [weak self] in
            guard let self else { return }
            if self.training == nil { self.endPlayer() } else { self.navigationController?.popViewController(animated: true) }     // back to the training's page
        }
        new.menu = { [weak self] in self?.menuSpot() }
        open(new, label: "SIMULATED: a made-up strong source")
    }

    /// Training: tell a teammate what to do (LeadPlayer.swift)
    private func startLeading() {
        guard player == nil, rundownCard == nil, placedAnchor != nil, let door = doorIn ?? wayIn else { return }
        guard let new = LeadPlayer(scan: scan.url, objects: scannedObjects, tags: tags, equipment: equipment?.items ?? [], floorY: RoomModelBuilder.floorY(of: room), door: door) else {
            say("This room has no readings yet, so there's nothing to lead someone through.", fades: true); return
        }
        new.onClose = { [weak self] in self?.endPlayer() }
        leaveModes()
        dock.show(nil)
        open(new, label: "SIMULATED: a practice source")
        guide?.wave()
        new.start()
    }

    /// The training made from this version, or a new one
    private func lessonTapped() {
        if let made = scan.finished.flatMap({ TrainingLibrary.app.existing(scan: scan.name, version: $0.version) }) { openTraining(made) } else { makeTraining() }
    }

    private func makeTraining() {
        TrainingViewController.make(from: scan, on: self) { [weak self] new in
            guard let self else { return }
            self.showLesson()
            let alert = UIAlertController(title: "Training made", message: "\"\(new.title)\" is on the home screen, under Training. This room stays as it is.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Stay here", style: .cancel))
            let open = UIAlertAction(title: "Open training", style: .default) { [weak self] _ in self?.openTraining(new) }
            alert.addAction(open)
            alert.preferredAction = open
            self.present(alert, animated: true)
        }
    }

    /// Takes this screen's place: two 3D views at once and one stops drawing
    private func openTraining(_ t: Training) {
        guard let nav = navigationController else { return }
        nav.setViewControllers(nav.viewControllers.filter { !($0 is WorkspaceARViewController) } + [TrainingViewController(t)], animated: true)
    }

    private func showLesson() {
        let team = try? SurveyFiles.readJSON(RetrievalFile.self, from: scan.url.appendingPathComponent(RetrievalFile.name))
        let saved = SavedPlans(team).all.count
        dock.hasPlans = saved > 0
        dock.sourceButton.detail = saved == 0 ? "Plan the job" : saved == 1 ? "1 saved plan" : "\(saved) saved plans"
        // Nobody should learn from a plan that goes over the limit
        dock.hasLesson = training == nil && scan.finished?.isDraft != true && TrainingLibrary.canTrain(scan.url) && team?.isOver != true
        guard dock.hasLesson, let version = scan.finished?.version else { return }
        dock.lessonButton.label = TrainingLibrary.app.existing(scan: scan.name, version: version) == nil ? "Turn into a training" : "Open the training"
    }

    /// "Can it get in?" for a placed machine (the check: EquipmentTrip.swift; what you see: EquipmentTripPlayer.swift)
    private func startTrip(_ machine: EquipmentPlacement) {
        guard player == nil, rundownCard == nil, placedAnchor != nil, let layout = try? RoomLayout.load(from: scan.url.appendingPathComponent("room.json")) else { return }
        guard let new = EquipmentTripPlayer(machine: machine, others: equipment?.items ?? [], room: layout.avoiding(tags),
                                            floorY: RoomModelBuilder.floorY(of: room), near: wayIn ?? SIMD2(machine.x, machine.z)) else {
            say("This scan has no doors or openings to come in through.", fades: true); return
        }
        new.onClose = { [weak self] in self?.endPlayer(); self?.equipment?.select(machine.id) }        // back to where you were, with Move at hand
        if !scan.isClosed { new.onMove = { [weak self] in self?.endPlayer(); self?.equipment?.select(machine.id, moving: true) } }
        leaveModes()
        equipment?.deselect()
        open(new, label: "SIMULATED drive")
        roomContent?.findEntity(named: EquipmentLayer.prefix + machine.id)?.isEnabled = false      // the one that drives stands in for it
    }

    private func open(_ new: any RoomPlayer, label: String) {
        player = new
        roomContent?.addChild(new.stageRoot)
        dock.isHidden = true
        stepButton.isHidden = true
        // Only the room and what's happening in it. Its own floor colors replace the heat map: this source is made up and much stronger
        rundownLayers = Dictionary(uniqueKeysWithValues: layerNames.map { ($0, ["Room", "Equipment"].contains($0)) })
        applyLayers()
        labelBeforePlayer = simulatedLabel.text
        simulatedLabel.text = "  \(label)  "
        new.card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(new.card)
        let g = view.safeAreaLayoutGuide, width = new.card.widthAnchor.constraint(equalTo: g.widthAnchor, constant: -24)
        width.priority = .init(999)
        NSLayoutConstraint.activate([
            new.card.centerXAnchor.constraint(equalTo: g.centerXAnchor), width,
            new.card.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
            new.card.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -8),
            new.card.topAnchor.constraint(greaterThanOrEqualTo: g.topAnchor, constant: 8),
        ])
        if let panel = (new as? LeadPlayer)?.panel {
            view.addSubview(panel)
            NSLayoutConstraint.activate([panel.topAnchor.constraint(equalTo: topLabels.bottomAnchor, constant: 8), panel.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -8)])
            underPanel = new.card.topAnchor.constraint(greaterThanOrEqualTo: panel.bottomAnchor, constant: 8)
        }
        showDoing()
    }

    private func endPlayer() {
        guard let old = player else { return }
        player = nil
        (old as? LeadPlayer)?.hush()
        if let plan = old as? PlanPlayer { guide?.comeBack(from: plan.wayIn); showLesson() }
        old.card.removeFromSuperview()
        (old as? LeadPlayer)?.panel.removeFromSuperview()
        underPanel = nil
        old.stageRoot.removeFromParent()
        rundownLayers = nil
        applyLayers()
        equipment?.refresh()                                  // brings back the machine that was driving
        simulatedLabel.text = labelBeforePlayer
        dock.isHidden = false
        refreshStepButton()
        showDoing()
    }

    // MARK: - Rundown (what it says: RoomFacts.swift; the card, voice and glow: RundownView.swift)

    private func rundownTapped() {
        guard rundownCard == nil, !rundownLoading, placedAnchor != nil else { return }
        replanIfAreasChanged(evenIfHidden: true)              // so it never talks about a route from before a red area
        rundownLoading = true
        dock.rundownButton.isBusy = true
        let folder = scan.url
        Task { [weak self] in
            // Checking every photo against the floor takes a moment, so it's done off the main thread
            let steps = await Task.detached(priority: .userInitiated) { try? Rundown.steps(RoomFacts.make(from: folder).inputs) }.value
            guard let self else { return }
            self.rundownLoading = false
            self.dock.rundownButton.isBusy = false
            guard self.placedAnchor != nil, self.view.window != nil else { return }      // left or re-placed meanwhile
            if let steps { self.startRundown(steps) } else { self.say("Couldn't read this scan's files.", fades: true) }
        }
    }

    /// `question` = these steps are the answer to it
    private func startRundown(_ steps: [RundownStep], question: String? = nil) {
        // Leave whatever mode is on and close any panel, then put the whole bottom of the screen away
        leaveModes()
        dock.show(nil)
        routeResultBeforeRundown = dock.routeResult
        dock.isHidden = true
        stepButton.isHidden = true

        let keyframes = KeyframeLookup.load(scanFolder: scan.url)
        let layout = try? RoomLayout.load(from: scan.url.appendingPathComponent("room.json"))
        let card = RundownCard(steps: steps, question: question)
        card.onAskMore = { [weak self] in self?.endRundown(); self?.askTapped() }
        card.canAnswer = !scan.isClosed
        card.onShow = { [weak self] in self?.light($0) }
        card.onAnswer = { [weak self] in self?.answerRundown($0, objectId: $1) }
        card.onClose = { [weak self] in self?.endRundown() }
        card.onDetails = { [weak self] in
            guard let self else { return }
            self.present(UINavigationController(rootViewController: FactSheetViewController(scan: self.scan)), animated: true)
        }
        card.suggestion = { [weak self] in self?.suggestedTag(on: $0) != nil }
        card.photo = { [weak self] id in
            guard let self, let keyframes, let object = self.room.objects.first(where: { $0.identifier.uuidString == id }) else { return nil }
            return ObjectPhoto.crop(of: object, scan: self.scan, keyframes: keyframes, layout: layout)
        }
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)
        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            card.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            card.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
        ])
        rundownCard = card
        card.start()
    }

    private func endRundown() {
        guard let card = rundownCard else { return }
        rundownCard = nil
        showAnswerWay([])
        guide?.finish()
        card.stop()
        card.removeFromSuperview()
        roomContent?.findEntity(named: RundownHighlight.name)?.removeFromParent()
        rundownLayers = nil
        applyLayers()
        // The rundown draws the route too. Its result stays only if one was on screen before.
        if let before = routeResultBeforeRundown { dock.routeResult = dock.routeResult ?? before } else { dock.routeResult = nil }
        routeResultBeforeRundown = nil
        dock.isHidden = false
        refreshStepButton()
    }

    /// Shows only what this point is about: the room and heat map stay, the route only for its own point, name pins never
    private func light(_ step: RundownStep) {
        guard let roomContent else { return }
        roomContent.findEntity(named: RundownHighlight.name)?.removeFromParent()
        rundownLayers = ["Room": true, "Heat map": true, "Readings": false, "Walk path": false, "Tags": false, "Route": step.part == .plan]
        applyLayers()
        if let glow = RundownHighlight.make(step.target, room: room, floorY: RoomModelBuilder.floorY(of: room)) { roomContent.addChild(glow) }
        if step.target == .route { suggestRouteTapped() }      // it draws itself while you listen
        var about: SIMD3<Float>?
        let floorY = RoomModelBuilder.floorY(of: room)
        switch step.target {
        case .spot(let p): about = [p.x, 0.1, p.y]
        case .objects(let ids) where ids.count == 1:
            about = room.objects.first { $0.identifier.uuidString == ids[0] }.map { let c = $0.transform.columns.3; return [c.x, c.y - floorY, c.z] }
        default: break
        }
        showAnswerWay(step.way)
        let way = step.way.last.map { (points: step.way, objective: $0) } ?? (routeAnimation == nil ? nil : lastRoute.map { r in (points: r.points.map { SIMD2($0[0], $0[2]) }, objective: SIMD2(r.objective[0], r.objective[1])) })
        guide?.explain(step, about: about, route: way, eye: arView.cameraTransform.translation)
    }

    /// A way that belongs to an answer (to the nearest door, or one nobody planned yet). It's only drawn: your saved route doesn't change
    private func showAnswerWay(_ way: [SIMD2<Float>]) {
        answerWay?.stop()
        answerWay?.root.removeFromParent()
        answerWay = nil
        guard way.count > 1, let roomContent else { return }
        let none = HeatMapGrid(originX: 0, originZ: 0, resolution: 1, width: 0, height: 0, unit: "uSv/h", values: [], uncertainty: [], inside: [])
        let line = RouteLayer.Animation(path: way, objectiveIndex: way.count - 1, grid: RouteLayer.grid(scan: scan, tags: tags)?.heat ?? none, floorY: RoomModelBuilder.floorY(of: room))
        line.root.name = "AnswerWay"                                        // not the Route layer: that one has its own switch
        roomContent.addChild(line.root)
        answerWay = line
        if UIAccessibility.isReduceMotionEnabled { line.showAll() } else { line.play() }
    }

    /// A suggested name on this object that nobody has answered yet ("Unknown object" isn't a name to keep)
    private func suggestedTag(on objectId: String) -> Tag? {
        tags.first { $0.anchorObjectId == objectId && $0.isPending && !$0.label.lowercased().contains("unknown") }
    }

    private func confirmed(_ name: String, _ objectId: String) -> String {
        guard let advice = Hazards.advice(for: name, on: tags.filter { $0.anchorObjectId == objectId }) else { return "Confirmed: \(name)." }
        let avoided = tags.contains { $0.anchorObjectId == objectId && $0.blocksRoute }
        return "Confirmed: \(name). Watch out: \(advice)" + (avoided ? " It's marked red for the route to avoid." : "")
    }

    private func answerRundown(_ answer: RundownCard.Answer, objectId: String) {
        func replace(_ answered: Tag) {
            var tag = answered
            tag.touch()
            if let i = tags.firstIndex(where: { $0.id == tag.id }) { tags[i] = tag } else { tags.append(tag) }
            saveTags()
        }
        switch answer {
        case .keep:
            guard let tag = suggestedTag(on: objectId) else { return }
            replace(AutoLabel.confirm(tag))
            rundownCard?.answered(confirmed(tag.label, objectId), stillAsking: false)
        case .reject:
            guard let tag = suggestedTag(on: objectId) else { return }
            replace(AutoLabel.reject(tag))
            rundownCard?.answered("Rejected. This object still has no confirmed name.", stillAsking: true)
        case .rename:
            let old = tags.first { $0.anchorObjectId == objectId && $0.isPending }
            let alert = UIAlertController(title: "What is it?", message: nil, preferredStyle: .alert)
            alert.addTextField { $0.text = old?.label; $0.placeholder = "Name (e.g. Drum)"; $0.autocapitalizationType = .sentences; $0.clearButtonMode = .always }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
                guard let self, let typed = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !typed.isEmpty, case let typed = String(typed.prefix(Tag.longestLabel)),
                      let object = self.room.objects.first(where: { $0.identifier.uuidString == objectId }) else { return }
                if let old { replace(AutoLabel.confirm(old, newLabel: typed)) }
                else {                                                                   // no suggestion: the person's own tag, on top of the object
                    let top = object.transform * SIMD4<Float>(0, object.dimensions.y / 2, 0, 1)
                    var tag = TagStore.newTag(at: SIMD3(top.x, top.y, top.z), anchorObjectId: objectId)
                    tag.label = typed
                    replace(tag)
                }
                self.rundownCard?.answered(self.confirmed(typed, objectId), stillAsking: false)
            })
            present(alert, animated: true)
        }
    }

    // MARK: - Tags

    private func addTagTapped() {
        let start = !addTagMode                              // choosing it again cancels
        leaveModes()
        addTagMode = start
        showMode()
    }

    /// A ray from the camera through the screen point, in the room's own coordinates (meters, scan frame)
    private func roomRay(at screenPoint: CGPoint) -> (origin: SIMD3<Float>, direction: SIMD3<Float>)? {
        guard let roomContent, let ray = arView.ray(through: screenPoint) else { return nil }
        let o = roomContent.convert(position: ray.origin, from: nil)
        let d = roomContent.convert(direction: ray.direction, from: nil)
        return (o, d)
    }

    /// Tap on an object: the pin goes on the surface the ray hits first. Missed every object: it goes on the floor.
    private func addTag(at screenPoint: CGPoint) {
        guard let (o, d) = roomRay(at: screenPoint) else { return }
        var best: (t: Float, objectId: String)?
        for object in room.objects {
            if let t = RayMath.hitBox(origin: o, direction: d, boxToWorld: object.transform, size: object.dimensions), t < (best?.t ?? .infinity) {
                best = (t, object.identifier.uuidString)
            }
        }
        var position: SIMD3<Float>
        var anchor: String?
        if let best {
            position = o + d * best.t
            anchor = best.objectId
        } else {
            let floorY = RoomModelBuilder.floorY(of: room)
            guard abs(d.y) > 1e-6, (floorY - o.y) / d.y > 0 else { return }
            position = o + d * ((floorY - o.y) / d.y)
        }
        let tag = TagStore.newTag(at: position, anchorObjectId: anchor)
        tags.append(tag)
        saveTags()
        leaveModes()                                          // one pin per tap on the button
        edit(tag, isNew: true)
    }

    /// Always the tag's card, also for a suggested name. Going through all the suggestions with photos has its own button.
    private func openTag(at screenPoint: CGPoint) -> Bool {
        guard let roomContent else { return false }
        let found = TagLayer.tapped(screenPoint, in: arView, room: roomContent, tags: tags)
        TagLayer.choose(found, at: screenPoint, on: self) { [weak self] in self?.edit($0, isNew: false) }
        return !found.isEmpty
    }

    /// The scan photo of the tag's object, on top of its card
    private func showPhoto(of tag: Tag, on card: UIViewController) {
        guard let object = room.objects.first(where: { $0.identifier.uuidString == tag.anchorObjectId }) else { return }
        let layout = try? RoomLayout.load(from: scan.url.appendingPathComponent("room.json"))
        guard let keyframes = KeyframeLookup.load(scanFolder: scan.url),
              let image = ObjectPhoto.crop(of: object, scan: scan, keyframes: keyframes, layout: layout) else {
            let alert = UIAlertController(title: "No clear scan photo of this object", message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            card.present(alert, animated: true)
            return
        }
        card.present(ScanPhotoViewController(image: image, caption: "Scan photo. The tag says: \(tag.label)\(tag.isPending ? "?" : ""). Something else may be in front of it."), animated: true)
    }

    /// The tag's card (TagCard.swift). On a finished plan it's read only.
    /// `screen`: Walkthrough opens it too.
    private func edit(_ tag: Tag, isNew: Bool, on screen: UIViewController? = nil, whenGone: (() -> Void)? = nil) {
        let id = tag.id
        let model = TagCardModel(tag, colors: team.colors, isNew: isNew, isClosed: scan.isClosed, change: { [weak self] how in
            guard let self, let i = self.tags.firstIndex(where: { $0.id == id }) else { return }
            var changed = self.tags[i]
            how(&changed)
            guard changed != self.tags[i] else { return }
            changed.touch()
            self.tags[i] = changed
            self.saveTags()
            self.tagCard?.tag = self.tags.first { $0.id == id } ?? changed       // with the red area, if its name called for one
        }, delete: { [weak self] in
            guard let self, let i = self.tags.firstIndex(where: { $0.id == id }) else { return }
            if self.tags[i].source == "ai" {
                self.tags[i] = AutoLabel.reject(self.tags[i])          // remembered, so it isn't suggested again
                self.tags[i].touch()
            } else { self.tags.remove(at: i) }
            self.tagCard = nil
            self.saveTags()
        })
        let card = TagCardScreen(rootView: TagCard(model))
        card.onGone = { [weak self] in
            self?.openTagName = nil
            self?.showDoing()
            whenGone?()
        }
        if tag.anchorObjectId != nil { model.showPhoto = { [weak self, weak card, weak model] in if let card, let model { self?.showPhoto(of: model.tag, on: card) } } }
        model.close = { [weak card] in card?.dismiss(animated: true) }
        card.sheetPresentationController?.detents = [.medium(), .large()]
        tagCard = model
        openTagName = isNew ? "a new tag" : tag.label
        showDoing()
        (screen ?? self).present(card, animated: true)
    }

    private func faceLabels() {
        if let roomContent { TagLayer.face(in: roomContent, camera: arView.cameraTransform.translation) }
    }

    private func saveTags() {
        guard !scan.isClosed, !isLeaving else { return }
        // Anything with a hazardous name gets a red area by itself (the rules: Hazards in RoomFacts.swift)
        let before = Set(tags.filter { $0.avoidSetBy == "app" }.map(\.id))
        tags = Hazards.marked(tags, objects: scannedObjects)
        let new = tags.filter { $0.avoidSetBy == "app" && !before.contains($0.id) }
        if !new.isEmpty, placedAnchor != nil {
            say("Marked red for the route to avoid: \(RoomFacts.tally(new.map(\.label))). Tap its pin to change that.", fades: true)
        }
        do { try TagStore.save(tags, to: scan.url.appendingPathComponent("tags.json")) }
        catch { couldNotSave(error) }
        shareTags()
        showLabelsProgress()
        rebuildTagLayer()
        NotificationCenter.default.post(name: .livePlanChanged, object: "tags")        // Walkthrough, if it's open on top
        // In a live room, whoever changed the area plans the new route for everyone, even if it isn't on their screen
        replanIfAreasChanged(evenIfHidden: LiveSession.shared.isLive(in: scan.name))
    }

    /// Plans the route again when a red area was added, removed or changed, so it never quietly runs through one.
    /// Only if there's a route on screen (or a saved one, with `evenIfHidden`), and not while a finger is shaping it.
    private func replanIfAreasChanged(evenIfHidden: Bool = false) {
        let areas = Set(tags.filter { $0.blocksRoute }.map(\.avoidKey))
        let hasSaved = FileManager.default.fileExists(atPath: scan.url.appendingPathComponent("route.json").path)
        guard !scan.isClosed, placedAnchor != nil, areas != plannedAreas, !drawMode, pickMode == .none, dragAnchor == nil,
              routeAnimation != nil || ((evenIfHidden || rundownCard != nil) && hasSaved) else { return }
        suggestRouteTapped()
        guard rundownCard != nil, routeAnimation != nil else { return }
        let folder = scan.url                                    // the rundown is open: what it says about the plan has to be about this route
        Task { [weak self] in
            let steps = await Task.detached(priority: .userInitiated) { try? Rundown.steps(FactInputs.load(from: folder)) }.value
            self?.rundownCard?.replacePlan((steps ?? []).filter { $0.part == .plan })
        }
    }

    // MARK: - Working together (LiveSession.swift; what's drawn: LiveUI.swift)

    private func startLive() {
        guard !scan.isClosed else { say("This version is finished. Tap Edit first, then work on it together.", fades: true); return }
        LiveUI.withName(on: self) { [weak self] name in
            guard let self else { return }
            LiveSession.shared.start(folder: self.scan.name, home: self.scan.url, title: self.scan.title, name: name, colors: self.team.colors)
            // What you made before you gave a name is yours too
            for i in self.tags.indices {
                if self.tags[i].author == "me" { self.tags[i].author = LiveSession.shared.myName }
                for k in self.tags[i].notes.indices where self.tags[i].notes[k].author == "me" { self.tags[i].notes[k].author = LiveSession.shared.myName }
            }
            self.goLive()
            self.saveTags()
            self.say("Live. On the other device: My rooms, then Join.", fades: true)
        }
    }

    private func goLive() {
        let live = LiveSession.shared
        sharedTags = tags
        people = LivePeople(floorY: RoomModelBuilder.floorY(of: room), room: scan.url.appendingPathComponent("room.json"))
        UIApplication.shared.isIdleTimerDisabled = true      // a phone that locks itself drops the connection
        live.onPeople = { [weak self] in self?.showLive() }
        live.currentPlan = { [weak self] in
            guard let self else { return LivePlan(tags: [], equipment: [], team: Team()) }
            return LivePlan(tags: self.tags, equipment: EquipmentStore.load(scanFolder: self.scan.url), route: self.lastRoute, team: Team.load(near: self.scan.url))
        }
        live.onAsk = { [weak self] name, code, answer in
            guard let self else { answer(false); return }
            let alert = UIAlertController(title: "\(name) wants to join", message: "Ask them for the code on their screen. It has to be:\n\(code)\n\nThey get this room with its photos, and can change the plan with you: tags, notes, equipment and the route.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "No", style: .cancel) { _ in answer(false) })
            alert.addAction(UIAlertAction(title: "Code matches, let in", style: .default) { _ in answer(true) })
            LiveUI.front(of: self).present(alert, animated: true)
        }
        live.onEnd = { [weak self] why in
            guard let self else { return }
            self.liveOver()
            let alert = UIAlertController(title: "Not live any more", message: why + (self.scan.name.hasSuffix("_live") ? "\n\nYou keep this copy in My rooms." : ""), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            LiveUI.front(of: self).present(alert, animated: true)
        }
        live.onChange = { [weak self] change, who in self?.take(change, by: who) }
        live.opened()
        showLive()
        if placedAnchor != nil { showSharedRoute(animate: false) }
        live.send(LiveUI.mark)
        refreshStepButton()
    }

    private func leaveLive(why: String? = nil) {
        guard LiveSession.shared.isLive(in: scan.name) else { return }
        LiveSession.shared.stop(why: why)
        liveOver()
    }

    private func liveOver() {
        UIApplication.shared.isIdleTimerDisabled = false
        roomContent?.findEntity(named: LivePeople.layerName)?.removeFromParent()
        people = nil
        wasReconnecting = false
        TagStore.liveName = nil
        liveLabel.isHidden = true
        refreshStepButton()
    }

    /// The line at the top: a dot in everyone's color, with their name. Tap it for who did what.
    private func showLive() {
        let live = LiveSession.shared
        TagStore.liveName = live.myName
        if team.colors != live.colors {                      // someone new
            team = Team.load(near: scan.url)
            team.colors.merge(live.colors) { _, new in new }
            team.save(to: scan.url)
            equipment?.team = team.colors
            rebuildTagLayer()
            NotificationCenter.default.post(name: .livePlanChanged, object: nil)
        }
        if live.isReconnecting != wasReconnecting {          // on top of every screen, so you see it in Walkthrough too
            wasReconnecting = live.isReconnecting
            LiveUI.toast(wasReconnecting ? "Connection lost." : "Connected again.", wasReconnecting ? "Reconnecting. Keep working, your changes are kept." : "Everything is up to date.",
                         wasReconnecting ? .darkGray : .systemGreen)
        }
        if live.isReconnecting {
            liveLabel.attributedText = NSAttributedString(string: "  Reconnecting… your changes are kept  ")
            liveLabel.isHidden = false
            return
        }
        let others = live.people.values.map(\.name).sorted()
        let text = NSMutableAttributedString(string: "  LIVE  ")
        for name in [live.myName] + others {
            text.append(NSAttributedString(string: "●", attributes: [.foregroundColor: TeamColor.of(name, team.colors) ?? .white, .strokeColor: UIColor.white, .strokeWidth: -4]))
            text.append(NSAttributedString(string: name == live.myName ? " You  " : " \(name)  "))
        }
        if others.isEmpty { text.append(NSAttributedString(string: "waiting for others  ")) }
        liveLabel.attributedText = text
        liveLabel.isHidden = false
    }

    /// Sends what changed here since the others last heard from us
    private func shareTags() {
        guard LiveSession.shared.isLive(in: scan.name) else { return }
        let change = TagChanges.between(sharedTags, tags)
        if !change.isEmpty {
            LiveSession.shared.send(.tags(change))
            LiveUI.did(LiveWords.tags(sharedTags, tags), by: LiveSession.shared.myName, in: scan, colors: team.colors)
        }
        sharedTags = tags
    }

    /// Someone else's change. Saved and drawn like our own, but not sent on (the host's LiveSession does that).
    private func take(_ change: LiveChange, by who: String) {
        guard !scan.isClosed, !isLeaving else { return }
        var lines: [String] = []
        switch change {
        case .tags(let changes):
            let old = tags
            takeTags(changes.applied(to: tags))
            lines = LiveWords.tags(old, tags)
        case .equipment(let changes):
            if let (old, new) = equipment?.take(changes) { lines = LiveWords.equipment(old, new) }
        case .route(let route):
            if takeRoute(route), !route.isMoving { lines = [route.file == nil ? "changed something, and now no route fits" : "changed the route"] }
        case .plan(let plan):                                // we just came in: this is how it is now
            var latest = plan.team
            latest.colors.merge(LiveSession.shared.colors) { _, new in new }
            latest.save(to: scan.url)
            team = latest
            equipment?.team = team.colors
            takeTags(plan.tags)
            _ = equipment?.take(.between(EquipmentStore.load(scanFolder: scan.url), plan.equipment))
            if let route = plan.route { _ = takeRoute(LiveRoute(file: route)) }
            rebuildTagLayer()
        }
        LiveUI.did(lines, by: who, in: scan, colors: team.colors)
        let what: String? = switch change { case .tags: "tags"; case .equipment: "equipment"; case .route: "route"; case .plan: nil }
        NotificationCenter.default.post(name: .livePlanChanged, object: what)
    }

    private func takeTags(_ new: [Tag]) {
        sharedTags = new
        guard new != tags else { return }                    // our own change coming back
        tags = new
        do { try TagStore.save(tags, to: scan.url.appendingPathComponent("tags.json")) }
        catch { couldNotSave(error) }
        showLabelsProgress()
        rebuildTagLayer()
        if let card = tagCard { if let tag = tags.first(where: { $0.id == card.tag.id }) { card.tag = tag } else { card.close() } }     // someone deleted it
        // No planning here: whoever made the change sends the new route
    }

    /// Someone else's route: shown exactly as they have it. False = not now, our own finger is on it (and ours goes out when it lifts).
    private func takeRoute(_ route: LiveRoute) -> Bool {
        guard dragAnchor == nil else { return false }
        guard let file = route.file else {
            plannedAreas = Set(tags.filter { $0.blocksRoute }.map(\.avoidKey))
            clearRouteDrawing()
            dock.routeResult = .says(route.problem)
            return true
        }
        do { try SurveyFiles.writeJSON(file, to: scan.url.appendingPathComponent("route.json")) }
        catch { couldNotSave(error) }
        lastRoute = file
        useShape(of: file)
        dock.hasRoute = true
        if placedAnchor != nil { showSharedRoute(animate: !route.isMoving && view.window != nil) }
        return true
    }

    /// Start, objective and the points someone dragged or drew, so planning goes on from this route
    private func useShape(of saved: RouteFile) {
        if saved.entry.count == 2 { chosenEntry = SIMD2(saved.entry[0], saved.entry[1]) }
        if saved.objective.count == 2 { chosenObjective = SIMD2(saved.objective[0], saved.objective[1]) }
        editedAnchors = saved.edited ? saved.anchors.filter { $0.count == 2 }.map { SIMD2($0[0], $0[1]) } : nil
        editedObjectiveAnchor = saved.edited ? saved.objectiveAnchor : 1
        editedFollowsDrawing = saved.edited && saved.followsDrawing ?? false
        plannedAreas = Set(tags.filter { saved.avoidedTags.contains($0.id) }.map(\.avoidKey))
    }

    /// The saved route, from the file. The balls to drag it by need planning, so they follow once it stands still.
    private func showSharedRoute(animate: Bool) {
        guard let saved = lastRoute, saved.points.count > 1, saved.points.allSatisfy({ $0.count == 3 }),
              let heat = currentGrid?.heat ?? (try? SurveyFiles.readJSON(HeatMapGrid.self, from: scan.url.appendingPathComponent("heatmap.json"))) else { return }
        clearRouteDrawing()
        currentPlan = nil
        let floorY = RoomModelBuilder.floorY(of: room)
        draw(RouteLayer.Animation(path: saved.points.map { SIMD2($0[0], $0[2]) }, objectiveIndex: saved.objectiveIndex, grid: heat, floorY: floorY), animate: animate) { [weak self] in
            guard let self else { return }
            var result = RouteLayer.summary(saved, title: saved.by.map { "Route by \($0)." } ?? "Saved route.")
            result.warning = self.machineWarning(saved.floorPoints).map { $0 + " Pick the start and end again to go around." }
            self.dock.routeResult = result
            self.dock.replayButton.label = "Replay route"
            let later = DispatchWorkItem { [weak self] in
                guard let self, let survey = self.survey, self.routeAnimation != nil, self.dragAnchor == nil,
                      let (plan, grid) = RouteLayer.plan(scan: self.scan, survey: survey, entry: self.chosenEntry, objective: self.chosenObjective, tags: self.tags,
                                                         anchors: self.editedAnchors, objectiveAnchor: self.editedObjectiveAnchor, followStraight: self.editedFollowsDrawing) else { return }
                self.currentPlan = plan
                self.currentGrid = grid
                let handles = RouteLayer.makeHandles(plan: plan, floorY: floorY)
                handles.isEnabled = self.isOn("Route") && self.rundownCard == nil
                self.roomContent?.addChild(handles)
            }
            self.handlesLater = later
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: later)
        }
    }

    /// Our own route changed. While a finger drags it, 10 times a second is enough.
    private func shareRoute(_ route: LiveRoute) {
        guard LiveSession.shared.isLive(in: scan.name), !route.isMoving || Date().timeIntervalSince(routeSent) > 0.1 else { return }
        routeSent = Date()
        LiveSession.shared.send(.route(route))
        if !route.isMoving, route.file != nil { LiveUI.did(["changed the route"], by: LiveSession.shared.myName, in: scan, colors: team.colors) }
    }

    /// Every frame: draw the others, and tell them where we are. In the room's frame, so it's right whatever size the model has.
    private func shareWhereIAm() {
        guard view.window != nil, let people, let roomContent, placedAnchor != nil else { return }
        let eye = roomContent.convert(position: arView.cameraTransform.translation, from: nil)
        people.update(in: roomContent, eye: eye, inside: false)
        guard let ray = roomRay(at: CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)) else { return }
        people.share(eye: eye, look: ray.1, inside: false, equipment: equipment?.measureBoxes ?? [])
    }

    /// Off while a finger draws or drags the route
    private func moveModel(_ on: Bool) {
        rootGestures.forEach { $0.isEnabled = on }
        orbit?.isEnabled = on
    }

    private func rebuildTagLayer() {
        guard let roomContent else { return }
        roomContent.findEntity(named: TagLayer.layerName)?.removeFromParent()
        let layer = TagLayer.make(tags, floorY: RoomModelBuilder.floorY(of: room), team: team.colors, look: tagLook)
        layer.isEnabled = isOn("Tags")
        roomContent.addChild(layer)
    }

    // MARK: - Route

    private static let startMark = "RouteStartMark"

    private func pickTapped() {
        let start = pickMode == .none                       // choosing it again cancels
        leaveModes()
        if start { pickMode = .start }
        showMode()
    }

    /// Turns a screen tap into a spot on the model's floor: a ray from the camera through the tap, cut with
    /// the floor level of the model (not the real table), then converted into the scan's own coordinates.
    private func pickFloorPoint(at screenPoint: CGPoint) {
        guard let roomContent, let ray = arView.ray(through: screenPoint) else { return }
        let floorWorld = roomContent.convert(position: SIMD3(0, RoomModelBuilder.floorY(of: room), 0), to: nil)
        guard abs(ray.direction.y) > 1e-4 else { return }
        let t = (floorWorld.y - ray.origin.y) / ray.direction.y
        guard t > 0 else { return }
        let local = roomContent.convert(position: ray.origin + ray.direction * t, from: nil)
        // Where a person can stand, closest to the tap. A tap beside the model isn't a place in the room
        guard let grid = RouteLayer.grid(scan: scan, tags: tags) else { say("Couldn't read this scan's files.", fades: true); return }
        let tapped = SIMD2(local.x, local.z)
        guard let cell = grid.nearestFreeCell(to: tapped), case let spot = grid.heat.cellCenter(col: cell.col, row: cell.row), simd_distance(spot, tapped) < 1 else {
            tellPick("Nobody can stand there. Tap open floor."); return
        }
        guard pickMode == .end, let start = pickedStart else {
            pickedStart = spot
            pickMode = .end
            markStart(spot)
            showMode()
            return
        }
        guard simd_distance(start, spot) >= 0.5 else { tellPick("That's where you start. Tap farther away."); return }
        let before = (editedAnchors, editedFollowsDrawing, chosenEntry, chosenObjective)
        (chosenEntry, chosenObjective) = (start, spot)
        editedAnchors = nil                                 // a fresh route: the way with the least dose
        editedFollowsDrawing = false
        leaveModes()
        suggestRouteTapped()
        if routeAnimation == nil { (editedAnchors, editedFollowsDrawing, chosenEntry, chosenObjective) = before }     // no way: the old route isn't lost
    }

    /// In the card itself: the line of help above the bar is hidden while a mode is on
    private func tellPick(_ problem: String) {
        dock.mode?.detail = problem
        UIAccessibility.post(notification: .announcement, argument: problem)
    }

    private func markStart(_ spot: SIMD2<Float>) {
        let mark = ModelEntity(mesh: .generateSphere(radius: 0.18), materials: [RouteLayer.material(RouteLayer.routeColor)])
        mark.name = Self.startMark
        mark.position = SIMD3(spot.x, RoomModelBuilder.floorY(of: room) + 0.18, spot.y)
        roomContent?.addChild(mark)
    }

    /// Plans (the router, Router.swift) and draws the route. Tapping again replays it.
    private func suggestRouteTapped() {
        if scan.isClosed { showAgreedRoute(animate: true); return }
        guard let survey else { return }
        dock.routeResult = nil
        // A drawn or dragged route goes where the person put its points, so points caught in a NEW red area are moved out first
        let areas = tags.filter { $0.blocksRoute }, new = areas.filter { !plannedAreas.contains($0.avoidKey) }
        if let points = editedAnchors, !new.isEmpty, let grid = RouteLayer.grid(scan: scan, tags: tags) {
            editedAnchors = Hazards.moveOut(points, of: new, grid: grid)
        }
        plannedAreas = Set(areas.map(\.avoidKey))
        guard let (plan, grid) = RouteLayer.plan(scan: scan, survey: survey, entry: chosenEntry, objective: chosenObjective, tags: tags,
                                                 anchors: editedAnchors, objectiveAnchor: editedObjectiveAnchor, followStraight: editedFollowsDrawing) else {
            clearRouteDrawing()
            let problem = areas.isEmpty ? ((equipment?.items.isEmpty ?? true) ? "No way through from the start to the end." : "No route found. The placed equipment may be blocking the way: move it, or pick another start or end.")
                                        : "No route gets around the red areas. Pick another start or end, or tap the pin in a red area to change it."
            dock.routeResult = .says(problem)
            shareRoute(LiveRoute(problem: problem))
            return
        }
        showRoute(plan, grid, animate: true)
    }

    private func clearRouteDrawing() {
        handlesLater?.cancel()
        routeAnimation?.stop()
        routeAnimation?.root.removeFromParent()
        roomContent?.findEntity(named: "RouteHandles")?.removeFromParent()
        routeAnimation = nil
        dock.canReplay = true
    }

    /// Draws a route (animated, or all at once while dragging), saves route.json, and fills in the dose label.
    private func showRoute(_ plan: RoutePlan, _ grid: RouteGrid, animate: Bool) {
        guard let roomContent else { return }
        clearRouteDrawing()
        currentPlan = plan
        currentGrid = grid
        let floorY = RoomModelBuilder.floorY(of: room)

        var file = RouteFile(plan: plan, settings: grid.settings, floorY: floorY,
                             avoidedTags: tags.filter { $0.blocksRoute }.map { $0.id }, edited: editedAnchors != nil, followsDrawing: editedFollowsDrawing)
        // Playing the same route again doesn't make it yours
        let isSame = lastRoute.map(file.isSameRoute) ?? false
        file.by = isSame ? lastRoute?.by : TagStore.author == "me" ? nil : TagStore.author
        file.at = isSame ? lastRoute?.at : ISO8601DateFormatter().string(from: Date())
        lastRoute = file
        do { try SurveyFiles.writeJSON(file, to: scan.url.appendingPathComponent("route.json")) }
        catch { couldNotSave(error) }
        if !isSame {
            shareRoute(LiveRoute(file: file, isMoving: dragAnchor != nil))
            NotificationCenter.default.post(name: .livePlanChanged, object: "route")
        }

        let animation = RouteLayer.Animation(path: plan.points, objectiveIndex: plan.objectiveIndex, grid: grid.heat, floorY: floorY)
        var result = RouteLayer.summary(plan, settings: grid.settings)
        if let by = file.by { result.details = "Route by \(by). " + result.details }
        let crossed = Hazards.crossed(by: plan.points, tags)
        let short = simd_distance(plan.objective, plan.hottest)
        if let warning = machineWarning(plan.points) { result.warning = warning }
        else if !crossed.isEmpty { result.warning = "Goes through a red area: \(RoomFacts.tally(crossed.map(\.label)))." }
        else if simd_distance(plan.entry, plan.objective) < 0.5 { result.warning = "The start and the end are the same place." }
        else if editedAnchors == nil, short > 1, tags.contains(where: { $0.blocksRoute }) {
            result.warning = "Stops \(RoomFacts.meters(short)) from the highest estimate."
        }
        draw(animation, animate: animate) { [weak self] in
            guard let self, self.currentPlan != nil else { return }
            self.dock.routeResult = result
            self.dock.replayButton.label = "Replay route"
            self.dock.hasRoute = true
            let handles = RouteLayer.makeHandles(plan: plan, floorY: floorY)
            handles.isEnabled = self.isOn("Route") && self.rundownCard == nil
            roomContent.addChild(handles)
        }
    }

    private func machineWarning(_ path: [SIMD2<Float>]) -> String? {
        let hit = RoomLayout.machines(on: path, equipment?.items ?? [])
        return hit.isEmpty ? nil : "Goes through the \(hit.map(\.name).joined(separator: " and the "))."
    }

    /// Puts a route on the model, drawing itself or all at once. `whenDone` runs once all of it shows.
    private func draw(_ animation: RouteLayer.Animation, animate: Bool, whenDone: @escaping () -> Void) {
        let finished = { [weak self] in
            self?.dock.canReplay = true
            whenDone()
        }
        animation.onFinish = finished
        roomContent?.addChild(animation.root)
        animation.root.isEnabled = isOn("Route")
        routeAnimation = animation
        if animate {
            dock.canReplay = false          // not while it is drawing
            animation.play()
        } else {
            animation.showAll()
            finished()
        }
    }

    // MARK: - Drawing a route with a finger

    private func drawTapped() {
        let start = !drawMode                                // choosing it again cancels
        leaveModes()
        if start { setDrawing(true) }
        showMode()
    }

    private func setDrawing(_ on: Bool) {
        drawMode = on
        moveModel(!on)                        // no sliding or turning the model while drawing
        roomContent?.findEntity(named: "DrawPreview")?.removeFromParent()
        drawStroke = []
        LiveUI.mark.draw = []
    }

    @objc private func handleDrawPan(_ g: UIPanGestureRecognizer) {
        guard drawMode else { return }
        switch g.state {
        case .began, .changed:
            guard let spot = floorSpot(at: g.location(in: arView)) else { return }
            if let last = drawStroke.last, simd_distance(last, spot) < 0.1 { return }          // a point every 10 cm is plenty
            drawStroke.append(spot)
            LiveUI.mark.draw = drawStroke
            showDrawPreview()
        case .ended:
            finishDrawing()
        case .cancelled, .failed:
            drawStroke = []
            LiveUI.mark.draw = []
            roomContent?.findEntity(named: "DrawPreview")?.removeFromParent()
        default: break
        }
    }

    /// The raw stroke as a thin white line while the finger is down
    private func showDrawPreview() {
        guard let roomContent else { return }
        roomContent.findEntity(named: "DrawPreview")?.removeFromParent()
        let y = RoomModelBuilder.floorY(of: room) + 0.1
        guard drawStroke.count >= 2, let mesh = RouteLayer.tube(drawStroke.map { SIMD3($0.x, y, $0.y) }, radius: 0.03) else { return }
        let preview = ModelEntity(mesh: mesh, materials: [RouteLayer.material(.white)])
        preview.name = "DrawPreview"
        roomContent.addChild(preview)
    }

    /// Finger lifted: clean the stroke up, plan through it, and draw the route.
    /// The first point is the entry, the last is the objective, and the route walks back to the entry.
    private func finishDrawing() {
        let stroke = drawStroke
        drawStroke = []
        roomContent?.findEntity(named: "DrawPreview")?.removeFromParent()
        guard let survey, stroke.count >= 2,
              let (_, grid) = RouteLayer.plan(scan: scan, survey: survey, tags: tags) else { leaveModes(); return }
        let key = grid.cleanSketch(stroke)
        guard key.count >= 2 else { leaveModes(); return }
        plannedAreas = Set(tags.filter { $0.blocksRoute }.map(\.avoidKey))       // they could see the red areas while drawing, so their line stands
        editedAnchors = key + key.dropLast().reversed()      // walk the drawn path, then retrace it back (never a new path that crosses it)
        editedFollowsDrawing = true
        editedObjectiveAnchor = key.count - 1
        leaveModes()                                         // leave draw mode (turns the model's gestures back on)
        suggestRouteTapped()
    }

    // MARK: - Dragging the route

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === drawPan { return drawMode }
        guard gestureRecognizer === dragPress else { return true }
        return pickMode == .none && !addTagMode && handle(at: dragPress.location(in: arView)) != nil
    }

    /// The handle under the finger, if any: a ray from the camera is tested against each handle ball
    private func handle(at screenPoint: CGPoint) -> (name: String, position: SIMD3<Float>)? {
        guard let (o, d) = roomRay(at: screenPoint),
              let handles = roomContent?.findEntity(named: "RouteHandles"), handles.isEnabled else { return nil }
        var best: (t: Float, name: String, position: SIMD3<Float>)?
        for h in handles.children {
            let radius: Float = h.name.hasPrefix(RouteLayer.anchorPrefix) ? 0.5 : 0.4          // generous: the model is small on screen
            if let t = RayMath.hitSphere(origin: o, direction: d, center: h.position, radius: radius), t < (best?.t ?? .infinity) {
                best = (t, h.name, h.position)
            }
        }
        return best.map { ($0.name, $0.position) }
    }

    /// Where a screen point lands on the model's floor, in the scan's (x, z)
    private func floorSpot(at screenPoint: CGPoint) -> SIMD2<Float>? {
        guard let (o, d) = roomRay(at: screenPoint) else { return nil }
        let floorY = RoomModelBuilder.floorY(of: room)
        guard abs(d.y) > 1e-6 else { return nil }
        let t = (floorY - o.y) / d.y
        guard t > 0 else { return nil }
        let p = o + d * t
        return SIMD2(p.x, p.z)
    }

    @objc private func handleDragPress(_ g: UILongPressGestureRecognizer) {
        let point = g.location(in: arView)
        switch g.state {
        case .began:
            guard let plan = currentPlan, let hit = handle(at: point) else { return }
            var anchors = editedAnchors ?? plan.anchors
            var objective = editedAnchors != nil ? editedObjectiveAnchor : plan.objectiveAnchor
            if hit.name.hasPrefix(RouteLayer.anchorPrefix), let k = Int(hit.name.dropFirst(RouteLayer.anchorPrefix.count)) {
                dragAnchor = k
            } else if hit.name.hasPrefix(RouteLayer.midPrefix), let j = Int(hit.name.dropFirst(RouteLayer.midPrefix.count)) {
                anchors.insert(SIMD2(hit.position.x, hit.position.z), at: j + 1)          // pulling a stretch adds a new point
                if j + 1 <= objective { objective += 1 }                                  // the objective moved one place along
                dragAnchor = j + 1
            }
            editedAnchors = anchors
            editedObjectiveAnchor = objective
            lastDragCell = nil
            moveModel(false)                                 // the model must not slide while dragging
            showDoing()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .changed:
            guard let k = dragAnchor, var anchors = editedAnchors, k < anchors.count, let grid = currentGrid, let spot = floorSpot(at: point) else { return }
            let cell = (Int((spot.x - grid.heat.originX) / grid.heat.resolution), Int((spot.y - grid.heat.originZ) / grid.heat.resolution))
            if let last = lastDragCell, last == cell { return }                           // only re-plan when the finger moves to a new cell
            lastDragCell = cell
            anchors[k] = spot
            editedAnchors = anchors
            if let plan = grid.planThrough(anchors: anchors, objectiveAnchor: editedObjectiveAnchor, followStraight: editedFollowsDrawing) {
                showRoute(plan, grid, animate: false)
                // keep the label out of the way while dragging
            }
        case .ended, .cancelled, .failed:
            moveModel(true)
            let wasDragging = dragAnchor != nil
            dragAnchor = nil
            showDoing()
            if wasDragging, let lastRoute { shareRoute(LiveRoute(file: lastRoute)) }      // where it ended up, for everyone
            replanIfAreasChanged()                               // a label may have come in during the drag
        default: break
        }
    }

}

/// Tells when it's gone, however it was closed
private final class TagCardScreen: UIHostingController<TagCard> {
    var onGone: (() -> Void)?
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        onGone?()
    }
}

/// A camera that circles the model, for devices without AR (the Mac): drag to turn, scroll or pinch to zoom
@MainActor
private final class OrbitCamera: NSObject {
    private let camera = PerspectiveCamera()
    private var center = SIMD3<Float>(0, 0, 0)
    private var lift: Float = 0, distance: Float = 1.5, yaw: Float = 0.5, pitch: Float = 0.8
    private let drag = UIPanGestureRecognizer(), scroll = UIPanGestureRecognizer(), pinch = UIPinchGestureRecognizer()
    var isEnabled = true { didSet { drag.isEnabled = isEnabled } }

    init(in view: ARView) {
        super.init()
        let anchor = AnchorEntity(world: .zero)
        anchor.addChild(camera)
        view.scene.addAnchor(anchor)
        camera.camera.near = 0.01
        drag.addTarget(self, action: #selector(dragged(_:)))
        drag.maximumNumberOfTouches = 1
        scroll.addTarget(self, action: #selector(scrolled(_:)))
        scroll.allowedScrollTypesMask = .all
        scroll.allowedTouchTypes = []                        // the wheel and trackpad only, not a finger
        pinch.addTarget(self, action: #selector(pinched(_:)))
        [drag, scroll, pinch].forEach(view.addGestureRecognizer)
        update()
    }

    func look(at bounds: BoundingBox) {
        center = bounds.center
        distance = max(bounds.boundingRadius * 2.95, 0.3)    // all of it fits across an upright phone
        update()
    }

    /// The part of the screen (0...1) that a card or the menu covers at the bottom: the room moves up, out from behind it
    func keepClear(of covered: Float) {
        let goal = max(covered - 0.15, 0) * 0.58                             // 0.15 = the title at the top; 0.58 = tan(half the view's height)
        guard abs(goal - lift) > 0.002 else { return }
        lift += (goal - lift) * (UIAccessibility.isReduceMotionEnabled ? 1 : 0.12)
        update()
    }

    private func update() {
        pitch = max(0.1, min(1.5, pitch))
        distance = max(0.15, min(8, distance))
        let turn = simd_quatf(angle: yaw, axis: [0, 1, 0]) * simd_quatf(angle: -pitch, axis: [1, 0, 0])
        camera.orientation = turn
        camera.position = center + turn.act([0, -lift * distance, distance])
    }

    @objc private func dragged(_ g: UIPanGestureRecognizer) {
        let d = g.translation(in: g.view)
        g.setTranslation(.zero, in: g.view)
        yaw -= Float(d.x) * 0.006
        pitch += Float(d.y) * 0.006
        update()
    }

    @objc private func scrolled(_ g: UIPanGestureRecognizer) {
        distance *= exp(-Float(g.translation(in: g.view).y) * 0.004)
        g.setTranslation(.zero, in: g.view)
        update()
    }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        distance /= max(Float(g.scale), 0.01)
        g.scale = 1
        update()
    }
}

extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        UIFont.systemFont(ofSize: pointSize, weight: weight)
    }
}

/// Tells that a finger touched the screen, and leaves the touch to everyone else
private final class TouchWatcher: UIGestureRecognizer {
    private let onTouch: () -> Void
    init(_ onTouch: @escaping () -> Void) {
        self.onTouch = onTouch
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false; delaysTouchesEnded = false
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { onTouch(); state = .failed }
}
