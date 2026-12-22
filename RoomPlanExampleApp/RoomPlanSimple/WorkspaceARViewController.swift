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
import ARKit
import RoomPlan
import Combine

final class WorkspaceARViewController: UIViewController, UIGestureRecognizerDelegate {

    private let scan: ScanFolder
    private let room: CapturedRoom
    private let arView = ARView(frame: .zero)
    private let hintLabel = UILabel()
    private let simulatedLabel = UILabel()
    private let legendBox = UIView()
    private let keyButton = UIButton(type: .system)
    private let factsButton = UIButton(type: .system)
    // The rundown (RundownView.swift): while it runs, everything else on the screen is put away
    private var rundownCard: RundownCard?
    private var rundownLoading = false
    private var rundownLayers: [String: Bool]?          // replaces the layer toggles meanwhile; the person's own choices aren't touched
    private var putAway: [UIView] = []
    private var hasLegend = false
    private var legendOpen = false
    private var placedAnchor: AnchorEntity?
    private let routeButton = UIButton(type: .system)
    private let routeLabel = UILabel()
    private var survey: SurveyData?
    private var roomContent: Entity?
    private var routeAnimation: RouteLayer.Animation?
    private let startButton = UIButton(type: .system)
    private let objectiveButton = UIButton(type: .system)
    private enum PickMode { case none, start, objective }
    private var pickMode = PickMode.none
    private var chosenEntry: SIMD2<Float>?          // (x, z) in the scan frame; nil = where the survey started
    private var chosenObjective: SIMD2<Float>?      // nil = free floor nearest the hottest spot
    private let tagButton = UIButton(type: .system)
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
    private let drawButton = UIButton(type: .system)
    private let drawPan = UIPanGestureRecognizer()
    private var drawMode = false
    private var drawStroke: [SIMD2<Float>] = []
    private var tags: [Tag] = []
    private var addTagMode = false
    private let labeler: ObjectLabeler = StandInLabeler()   // the swappable part: Groq goes here later
    private var labelTask: Task<Void, Never>?               // set while labels are being made
    private var labelError: Error?                          // why the last run stopped early
    private lazy var labelsItem = UIBarButtonItem(title: "Labels", style: .plain, target: self, action: #selector(labelsTapped))
    private let layerStack = UIStackView()
    // Equipment (shared editor; the same one Walkthrough uses)
    private var equipment: EquipmentEditor?
    private let equipmentButton = UIButton(type: .system)
    private let lifeSizeButton = UIButton(type: .system)
    private var measure: MeasureTool?
    private let measureButton = UIButton(type: .system)
    private var lifeSize = false
    private var tableTransform: Transform?            // the model's place/turn/size before switching to life size
    /// The layer toggles. Defaults keep the view clean: the raw dots and the walk trail start OFF.
    private var layerOn: [String: Bool] = ["Room": true, "Heat map": true, "Readings": false, "Walk path": false, "Route": true, "Tags": true, "Equipment": true]
    private let layerNames = ["Room", "Heat map", "Readings", "Walk path", "Route", "Tags", "Equipment"]
    private static let surveyLayerNames: [String: String] = ["Heat map": "HeatMapLayer", "Readings": "ReadingsLayer",
                                                              "Walk path": "SurveyTrail", "Route": "RouteLayer", "Tags": TagLayer.layerName,
                                                              "Equipment": EquipmentLayer.layerName]

    init(scan: ScanFolder, room: CapturedRoom) {
        self.scan = scan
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
        title = scan.name
        view.backgroundColor = .black

        // Turn off the fancy rendering effects. The big scan crashed the GPU with
        // "meshShadowCalculateMip: missing Threadgroup Memory binding" (a RealityKit shadow shader),
        // and a planning view doesn't need shadows, blur or environment lighting anyway.
        arView.renderOptions.insert(.disableGroundingShadows)
        arView.renderOptions.insert(.disableMotionBlur)
        arView.renderOptions.insert(.disableDepthOfField)
        arView.renderOptions.insert(.disableAREnvironmentLighting)

        arView.frame = view.bounds
        arView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(arView)

        let coaching = ARCoachingOverlayView()
        coaching.session = arView.session
        coaching.goal = .horizontalPlane
        coaching.activatesAutomatically = true
        coaching.frame = view.bounds
        coaching.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(coaching)

        setupHint()
        setupSimulatedLabel()
        setupLegendBox()
        setupRouteUI()
        loadPlanFile()
        setupLayerToggles()
        setupEquipment()
        updateHint(placed: false)
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(title: "Re-place", style: .plain, target: self, action: #selector(replaceTapped)),
            UIBarButtonItem(title: "Walk", style: .plain, target: self, action: #selector(walkTapped)),  // EXPERIMENT: Walkthrough
            labelsItem
        ]
        autoLabel()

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

        // Every frame: turn the tag labels to face the camera so they read from any side
        updateSubscription = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] _ in
            self?.faceLabels()
            if let glow = self?.roomContent?.findEntity(named: RundownHighlight.name) { RundownHighlight.pulse(glow, time: CACurrentMediaTime()) }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let configuration = ARWorldTrackingConfiguration()
        configuration.planeDetection = [.horizontal]
        arView.session.run(configuration)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        endRundown()
        arView.session.pause()
    }

    // MARK: - Placing

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard rundownCard == nil else { return }    // the rundown has its own buttons
        guard placedAnchor == nil else {            // after placing, touches are scale/rotate/move gestures...
            let point = gesture.location(in: arView)
            if pickMode != .none { pickFloorPoint(at: point) }                            // ...unless picking a start/objective
            else if addTagMode { addTag(at: point) }                                      // ...or adding a tag
            else if let measure, measure.handleTap(ray: roomRay(at: point)) { }            // ...or measuring
            else if let equipment, equipment.handleTap(ray: roomRay(at: point), floor: floorSpot(at: point)) { }   // ...or equipment
            else { editTagIfTapped(at: point) }                                           // ...or tapping an existing pin
            return
        }

        let point = gesture.location(in: arView)
        guard let hit = arView.raycast(from: point, allowing: .estimatedPlane, alignment: .horizontal).first else {
            hintLabel.text = "  No surface found there. Move the phone slowly over the floor or a table, then tap.  "
            return
        }

        let root = makeRoot()
        let anchor = AnchorEntity(raycastResult: hit)
        anchor.addChild(root)
        arView.scene.addAnchor(anchor)
        rootGestures = arView.installGestures([.translation, .rotation, .scale], for: root)

        placedAnchor = anchor
        simulatedLabel.isHidden = false
        keyButton.isHidden = !hasLegend
        legendBox.isHidden = !(hasLegend && legendOpen)
        routeButton.isHidden = survey == nil
        startButton.isHidden = survey == nil
        objectiveButton.isHidden = survey == nil
        layerStack.isHidden = false
        tagButton.isHidden = false
        drawButton.isHidden = survey == nil
        equipmentButton.isHidden = false
        lifeSizeButton.isHidden = false
        factsButton.isHidden = false
        measureButton.isHidden = false
        lifeSize = false
        tableTransform = nil
        styleLifeSizeButton()
        applyLayers()
        updateHint(placed: true)
    }

    private func makeRoot() -> ModelEntity {
        let content = RoomModelBuilder.build(from: room)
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
            self.tags = TagStore.load(from: scan.url.appendingPathComponent("tags.json"))
            // The last route comes back (the button then shows it instead of planning a new one):
            // its start and objective always, and the dragged/drawn shape if it was edited
            if let saved = try? SurveyFiles.readJSON(RouteFile.self, from: scan.url.appendingPathComponent("route.json")) {
                if saved.entry.count == 2 { chosenEntry = SIMD2(saved.entry[0], saved.entry[1]) }
                if saved.objective.count == 2 { chosenObjective = SIMD2(saved.objective[0], saved.objective[1]) }
                if saved.edited {
                    editedAnchors = saved.anchors.map { SIMD2($0[0], $0[1]) }
                    editedObjectiveAnchor = saved.objectiveAnchor
                    editedFollowsDrawing = saved.followsDrawing ?? false
                } else {
                    editedAnchors = nil; editedFollowsDrawing = false
                }
                routeButton.configuration?.title = "Show saved route"
            } else {
                editedAnchors = nil; editedFollowsDrawing = false
            }
            rebuildTagLayer()
            simulatedLabel.text = "  SIMULATED radiation readings (\(survey.readings.count))  "
        } else {
            simulatedLabel.text = "  No scan_path.csv in this scan: no simulated survey  "
            hasLegend = false
        }

        let root = ModelEntity()
        root.name = "WorkspaceRoot"
        root.addChild(content)
        root.scale = SIMD3<Float>(repeating: 0.1)   // 1:10, a ~10 m house becomes ~1 m wide

        // Gestures need a collision shape to know what was touched: use the room's bounding box
        let bounds = content.visualBounds(relativeTo: root)
        let shape = ShapeResource.generateBox(size: bounds.extents).offsetBy(translation: bounds.center)
        root.collision = CollisionComponent(shapes: [shape])
        return root
    }

    /// EXPERIMENT: step inside the same room (Walkthrough). Back returns here; nothing here is changed.
    @objc private func walkTapped() {
        navigationController?.pushViewController(WalkthroughViewController(scan: scan, room: room), animated: true)
    }

    @objc private func replaceTapped() {
        endRundown()
        factsButton.isHidden = true
        if let anchor = placedAnchor {
            arView.scene.removeAnchor(anchor)
            placedAnchor = nil
        }
        simulatedLabel.isHidden = true
        keyButton.isHidden = true
        legendBox.isHidden = true
        routeAnimation?.stop()
        routeAnimation = nil
        routeButton.isHidden = true
        startButton.isHidden = true
        objectiveButton.isHidden = true
        pickMode = .none
        chosenEntry = nil
        chosenObjective = nil
        routeLabel.isHidden = true
        layerStack.isHidden = true
        tagButton.isHidden = true
        drawButton.isHidden = true
        equipmentButton.isHidden = true
        lifeSizeButton.isHidden = true
        measureButton.isHidden = true
        measure?.setOn(false)
        equipment?.deselect()
        if drawMode { drawTapped() }
        addTagMode = false
        updateHint(placed: false)
    }

    // MARK: - Labels

    private func setupSimulatedLabel() {
        simulatedLabel.textColor = .white
        simulatedLabel.backgroundColor = UIColor.systemRed.withAlphaComponent(0.85)
        simulatedLabel.font = .preferredFont(forTextStyle: .footnote).withWeight(.bold)
        simulatedLabel.layer.cornerRadius = 8
        simulatedLabel.clipsToBounds = true
        simulatedLabel.isHidden = true
        simulatedLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(simulatedLabel)
        NSLayoutConstraint.activate([
            simulatedLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            simulatedLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        ])
    }

    // MARK: - Legend

    /// The key is a tab: a small "Key" button that opens and closes the legend (closed by default)
    private func setupLegendBox() {
        var config = UIButton.Configuration.filled()
        config.title = "Key  ▸"
        config.baseBackgroundColor = UIColor.black.withAlphaComponent(0.65)
        config.baseForegroundColor = .white
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        keyButton.configuration = config
        keyButton.isHidden = true
        keyButton.addTarget(self, action: #selector(keyTapped), for: .touchUpInside)
        keyButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(keyButton)

        legendBox.backgroundColor = UIColor.black.withAlphaComponent(0.65)
        legendBox.layer.cornerRadius = 10
        legendBox.isHidden = true
        legendBox.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(legendBox)

        config.title = "▶ Rundown"
        config.baseBackgroundColor = .systemOrange
        config.baseForegroundColor = .black
        factsButton.configuration = config
        factsButton.isHidden = true
        factsButton.addTarget(self, action: #selector(rundownTapped), for: .touchUpInside)
        factsButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(factsButton)

        NSLayoutConstraint.activate([
            factsButton.leadingAnchor.constraint(equalTo: keyButton.trailingAnchor, constant: 8),
            factsButton.centerYAnchor.constraint(equalTo: keyButton.centerYAnchor),
            keyButton.topAnchor.constraint(equalTo: simulatedLabel.bottomAnchor, constant: 8),
            keyButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            legendBox.topAnchor.constraint(equalTo: keyButton.bottomAnchor, constant: 6),
            legendBox.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
        ])
    }

    @objc private func keyTapped() {
        legendOpen.toggle()
        legendBox.isHidden = !legendOpen
        keyButton.configuration?.title = legendOpen ? "Key  ▾" : "Key  ▸"
    }

    private func fillLegend(_ legend: SurveyLayer.Legend) {
        legendBox.subviews.forEach { $0.removeFromSuperview() }

        func label(_ text: String, bold: Bool = false, color: UIColor = .white) -> UILabel {
            let l = UILabel()
            l.text = text
            l.textColor = color
            l.numberOfLines = 0
            l.font = bold ? UIFont.systemFont(ofSize: 12, weight: .bold) : UIFont.systemFont(ofSize: 11)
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
        rows.append(label("Colors are relative to this survey's hottest reading (\(peakText) µSv/h). Green does not mean safe.",
                          color: UIColor.white.withAlphaComponent(0.7)))
        rows.append(label("Floor color is an estimate between the readings. Faded floor = far from any reading, less certain.",
                          color: UIColor.white.withAlphaComponent(0.7)))
        rows.append(label("Walk path", bold: true))
        rows.append(row(color: SurveyLayer.trailColor, text: "path the phone walked", line: true))
        rows.append(row(color: SurveyLayer.startColor, text: "survey start", round: true))
        rows.append(row(color: SurveyLayer.endColor, text: "survey end", round: true))
        rows.append(label("Suggested route (tap Suggest route)", bold: true))
        rows.append(row(color: RouteLayer.routeColor, text: "route in and out, least dose", line: true))
        rows.append(row(color: RouteLayer.pulseColor, text: "pulses where it crosses the hottest zone", round: true))
        rows.append(row(color: RouteLayer.routeColor, text: "objective: free floor nearest the hottest spot", round: true))
        rows.append(label("Walls are assumed 10 cm concrete (RoomPlan walls have no thickness), so heat is blocked by walls. Doors are open gaps.",
                          color: UIColor.white.withAlphaComponent(0.7)))

        let stack = UIStackView(arrangedSubviews: rows)
        stack.axis = .vertical
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        legendBox.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: legendBox.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: legendBox.bottomAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: legendBox.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: legendBox.trailingAnchor, constant: -10),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 190),
        ])
        hasLegend = true
    }

    // MARK: - Layer toggles

    private func setupLayerToggles() {
        layerStack.axis = .vertical
        layerStack.spacing = 6
        layerStack.alignment = .trailing
        layerStack.isHidden = true
        layerStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(layerStack)
        for name in layerNames {
            let button = UIButton(type: .system)
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.layerOn[name] = !(self.layerOn[name] ?? true)
                self.applyLayers()
                self.savePlanFile()
            }, for: .touchUpInside)
            layerStack.addArrangedSubview(button)
        }
        NSLayoutConstraint.activate([
            layerStack.topAnchor.constraint(equalTo: simulatedLabel.bottomAnchor, constant: 8),
            layerStack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
        ])
        var tagConfig = UIButton.Configuration.filled()
        tagConfig.title = "＋ Tag"
        tagConfig.baseBackgroundColor = TagLayer.pinColor
        tagConfig.baseForegroundColor = .white
        tagConfig.cornerStyle = .capsule
        tagButton.configuration = tagConfig
        tagButton.isHidden = true
        tagButton.addTarget(self, action: #selector(addTagTapped), for: .touchUpInside)
        tagButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tagButton)
        var drawConfig = UIButton.Configuration.filled()
        drawConfig.title = "✎ Draw route"
        drawConfig.baseBackgroundColor = RouteLayer.routeColor
        drawConfig.baseForegroundColor = .white
        drawConfig.cornerStyle = .capsule
        drawButton.configuration = drawConfig
        drawButton.isHidden = true
        drawButton.addTarget(self, action: #selector(drawTapped), for: .touchUpInside)
        drawButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(drawButton)
        NSLayoutConstraint.activate([
            tagButton.topAnchor.constraint(equalTo: layerStack.bottomAnchor, constant: 10),
            tagButton.trailingAnchor.constraint(equalTo: layerStack.trailingAnchor),
            drawButton.topAnchor.constraint(equalTo: tagButton.bottomAnchor, constant: 8),
            drawButton.trailingAnchor.constraint(equalTo: layerStack.trailingAnchor),
        ])
        applyLayers()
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
                                   "Walk path": "walk_path", "Route": "route", "Tags": "tags", "Equipment": "equipment"]
    private var planCreated: String?

    private func loadPlanFile() {
        guard let plan = try? SurveyFiles.readJSON(PlanFile.self, from: scan.url.appendingPathComponent("plan.json")) else { return }
        planCreated = plan.created
        for (toggle, key) in Self.planKeys { if let on = plan.layers[key] { layerOn[toggle] = on } }
    }

    private func savePlanFile() {
        let now = ISO8601DateFormatter().string(from: Date())
        var layers: [String: Bool] = [:]
        for (toggle, key) in Self.planKeys { layers[key] = layerOn[toggle] ?? true }
        let plan = PlanFile(scan: scan.name, layers: layers, created: planCreated ?? now, updated: now)
        planCreated = plan.created
        do { try SurveyFiles.writeJSON(plan, to: scan.url.appendingPathComponent("plan.json")) }
        catch { print("⚠️ Could not save plan.json: \(error)") }
    }

    private func isOn(_ layer: String) -> Bool { rundownLayers?[layer] ?? layerOn[layer] ?? true }

    /// Shows/hides each layer to match the toggles and restyles the buttons (filled = on)
    private func applyLayers() {
        for (name, view) in zip(layerNames, layerStack.arrangedSubviews) {
            guard let button = view as? UIButton else { continue }
            let on = layerOn[name] ?? true
            var config = on ? UIButton.Configuration.filled() : UIButton.Configuration.tinted()
            config.title = name
            config.baseBackgroundColor = on ? UIColor.black.withAlphaComponent(0.7) : UIColor.black.withAlphaComponent(0.5)
            config.baseForegroundColor = on ? .white : UIColor.white.withAlphaComponent(0.5)
            config.cornerStyle = .capsule
            config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = .systemFont(ofSize: 12, weight: .semibold); return a }
            button.configuration = config
        }
        guard let content = roomContent else { return }
        let layerEntityNames = Set(Self.surveyLayerNames.values)
        for child in content.children {
            if layerEntityNames.contains(child.name) { continue }
            child.isEnabled = isOn("Room")          // everything else in the room content is the scan's boxes
        }
        for (toggle, entityName) in Self.surveyLayerNames {
            content.findEntity(named: entityName)?.isEnabled = isOn(toggle)
        }
        content.findEntity(named: "RouteHandles")?.isEnabled = isOn("Route") && rundownCard == nil
        if let equipment, equipment.isVisible != (layerOn["Equipment"] ?? true) { equipment.isVisible = layerOn["Equipment"] ?? true }
    }

    // MARK: - Equipment

    private func setupEquipment() {
        let layout = try? RoomLayout.load(from: scan.url.appendingPathComponent("room.json"))
        let editor = EquipmentEditor(scanFolder: scan.url, layout: layout, floorY: RoomModelBuilder.floorY(of: room), host: self)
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
        equipment = editor

        // Measure: tap two points, get the distance (same tool as Walkthrough). Placed equipment can be tapped too.
        let tool = MeasureTool(scanFolder: scan.url, floorY: RoomModelBuilder.floorY(of: room), includeCeiling: false, host: self,
                               extraBoxes: { [weak editor] in editor?.measureBoxes ?? [] })
        tool.onToggle = { [weak self] on in
            guard let self else { return }
            self.measureButton.configuration?.title = on ? "Measuring… tap to stop" : "📏 Measure"
            self.measureButton.configuration?.baseBackgroundColor = on ? .systemGreen : UIColor.systemTeal
            if on {
                self.equipment?.deselect()
                if self.pickMode != .none { self.pickMode = .none }
                if self.addTagMode { self.addTagTapped() }
                if self.drawMode { self.drawTapped() }
            }
        }
        measure = tool

        for (button, title, color, action) in [
            (equipmentButton, "＋ Equipment", UIColor(red: 0.10, green: 0.42, blue: 0.78, alpha: 1), #selector(equipmentTapped)),
            (lifeSizeButton, "Life size", UIColor.darkGray, #selector(lifeSizeTapped)),
            (measureButton, "📏 Measure", UIColor.systemTeal, #selector(measureTapped)),
        ] {
            var config = UIButton.Configuration.filled()
            config.title = title
            config.baseBackgroundColor = color
            config.baseForegroundColor = .white
            config.cornerStyle = .capsule
            button.configuration = config
            button.isHidden = true
            button.addTarget(self, action: action, for: .touchUpInside)
            button.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(button)
        }
        NSLayoutConstraint.activate([
            equipmentButton.topAnchor.constraint(equalTo: drawButton.bottomAnchor, constant: 8),
            equipmentButton.trailingAnchor.constraint(equalTo: layerStack.trailingAnchor),
            lifeSizeButton.topAnchor.constraint(equalTo: equipmentButton.bottomAnchor, constant: 8),
            lifeSizeButton.trailingAnchor.constraint(equalTo: layerStack.trailingAnchor),
            measureButton.topAnchor.constraint(equalTo: lifeSizeButton.bottomAnchor, constant: 8),
            measureButton.trailingAnchor.constraint(equalTo: layerStack.trailingAnchor),
        ])
    }

    @objc private func measureTapped() { measure?.toggle() }

    @objc private func equipmentTapped() {
        measure?.setOn(false)
        if pickMode != .none { pickMode = .none }
        if addTagMode { addTagTapped() }
        if drawMode { drawTapped() }
        equipment?.openCatalog()
    }

    private func styleLifeSizeButton() {
        lifeSizeButton.configuration?.title = lifeSize ? "Back to table size" : "Life size (1:1)"
        lifeSizeButton.configuration?.baseBackgroundColor = lifeSize ? .systemOrange : .darkGray
    }

    /// Same room, same equipment, scale 1:1 instead of 1:10. The selected machine (or the room's middle) lands on the
    /// spot where the model was placed. NOT lined up with the real room automatically (that needs alignment, stretch X2).
    @objc private func lifeSizeTapped() {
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
            hintLabel.text = "  LIFE SIZE 1:1. Real equipment size. Not lined up with the real room: for that, Re-place on the floor and drag. Walk around it.  "
        } else {
            if let t = tableTransform { root.transform = t }
            updateHint(placed: true)
        }
        styleLifeSizeButton()
    }

    // MARK: - Smart labels (AutoLabel.swift)

    /// Runs when the scan opens: suggests a label for every object that doesn't have a tag yet.
    /// They're saved with the scan, so the next time it opens they're already there.
    private func autoLabel() {
        guard labelTask == nil else { return }
        tags = TagStore.load(from: scan.url.appendingPathComponent("tags.json"))
        labelError = nil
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
        let todo = AutoLabel.unlabeled(all, existing: tags)
        guard !todo.isEmpty else { updateLabelsItem(); return }
        labelTask = Task { [weak self, labeler] in
            let error = await AutoLabel.run(objects: todo, labeler: labeler) { new in
                guard let self else { return }
                // Skip anything that got a tag by hand while the labeler was working
                let tagged = Set(self.tags.compactMap(\.anchorObjectId))
                self.tags += new.filter { !tagged.contains($0.anchorObjectId ?? "") }
                self.saveTags()
            }
            self?.labelingEnded(error)
        }
        updateLabelsItem()
    }

    private func labelingEnded(_ error: Error?) {
        labelTask = nil
        labelError = error
        if let error { print("⚠️ \(labeler.name) stopped: \(error)") }
        updateLabelsItem()
    }

    private var unlabeledCount: Int {
        let tagged = Set(tags.compactMap(\.anchorObjectId))
        return room.objects.filter { !tagged.contains($0.identifier.uuidString) }.count
    }

    private func updateLabelsItem() {
        let count = tags.filter(\.isPending).count
        if labelTask != nil { labelsItem.title = "Labeling \(room.objects.count - unlabeledCount)/\(room.objects.count)" }
        else { labelsItem.title = count > 0 ? "Labels (\(count))" : unlabeledCount > 0 ? "Labels !" : "Labels ✓" }
    }

    @objc private func labelsTapped() {
        let pending = tags.filter(\.isPending)
        if !pending.isEmpty { review(pending); return }         // works while more are still loading
        guard labelTask == nil else { return }
        let missing = unlabeledCount
        let alert = UIAlertController(title: missing > 0 ? "\(missing) of \(room.objects.count) objects have no label" : "All labels checked",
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
            self.saveTags()
        }
        present(screen, animated: true)
    }

    // MARK: - Rundown (what it says: RoomFacts.swift; the card, voice and glow: RundownView.swift)

    @objc private func rundownTapped() {
        guard rundownCard == nil, !rundownLoading, placedAnchor != nil else { return }
        rundownLoading = true
        factsButton.configuration?.title = "Working it out…"
        let folder = scan.url
        Task { [weak self] in
            // Checking every photo against the floor takes a moment, so it's done off the main thread
            let steps = await Task.detached(priority: .userInitiated) { try? Rundown.steps(RoomFacts.make(from: folder).inputs) }.value
            guard let self else { return }
            self.rundownLoading = false
            self.factsButton.configuration?.title = "▶ Rundown"
            guard self.placedAnchor != nil, self.view.window != nil else { return }      // left or re-placed meanwhile
            if let steps { self.startRundown(steps) } else { self.hintLabel.text = "  Couldn't read this scan's files.  " }
        }
    }

    private func startRundown(_ steps: [RundownStep]) {
        // Leave whatever mode is on, then put every other control away
        measure?.setOn(false)
        equipment?.deselect()
        if addTagMode { addTagTapped() }
        if drawMode { drawTapped() }
        if pickMode != .none {
            pickMode = .none
            startButton.configuration?.baseBackgroundColor = RouteLayer.routeColor
            objectiveButton.configuration?.baseBackgroundColor = RouteLayer.routeColor
        }
        let controls = [layerStack, keyButton, legendBox, factsButton, routeButton, startButton, objectiveButton, routeLabel,
                        tagButton, drawButton, equipmentButton, lifeSizeButton, measureButton, hintLabel]
        putAway = controls.filter { !$0.isHidden }
        putAway.forEach { $0.isHidden = true }

        let keyframes = KeyframeLookup.load(scanFolder: scan.url)
        let layout = try? RoomLayout.load(from: scan.url.appendingPathComponent("room.json"))
        let card = RundownCard(steps: steps)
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
        card.stop()
        card.removeFromSuperview()
        roomContent?.findEntity(named: RundownHighlight.name)?.removeFromParent()
        rundownLayers = nil
        applyLayers()
        putAway.forEach { $0.isHidden = false }
        putAway = []
    }

    /// Shows only what this point is about: the room and heat map stay, the route only for its own point, name pins never
    private func light(_ step: RundownStep) {
        guard let roomContent else { return }
        roomContent.findEntity(named: RundownHighlight.name)?.removeFromParent()
        rundownLayers = ["Room": true, "Heat map": true, "Readings": false, "Walk path": false, "Tags": false, "Route": step.target == .route]
        applyLayers()
        if let glow = RundownHighlight.make(step.target, room: room, floorY: RoomModelBuilder.floorY(of: room)) { roomContent.addChild(glow) }
        if step.target == .route { suggestRouteTapped() }      // it draws itself while you listen
    }

    /// A suggested name on this object that nobody has answered yet ("Unknown object" isn't a name to keep)
    private func suggestedTag(on objectId: String) -> Tag? {
        tags.first { $0.anchorObjectId == objectId && $0.isPending && !$0.label.lowercased().contains("unknown") }
    }

    private func answerRundown(_ answer: RundownCard.Answer, objectId: String) {
        func replace(_ tag: Tag) {
            if let i = tags.firstIndex(where: { $0.id == tag.id }) { tags[i] = tag } else { tags.append(tag) }
            saveTags()
        }
        switch answer {
        case .keep:
            guard let tag = suggestedTag(on: objectId) else { return }
            replace(AutoLabel.confirm(tag))
            rundownCard?.answered("Confirmed: \(tag.label).", stillAsking: false)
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
                guard let self, let typed = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !typed.isEmpty,
                      let object = self.room.objects.first(where: { $0.identifier.uuidString == objectId }) else { return }
                if let old { replace(AutoLabel.confirm(old, newLabel: typed)) }
                else {                                                                   // no suggestion: the person's own tag, on top of the object
                    let top = object.transform * SIMD4<Float>(0, object.dimensions.y / 2, 0, 1)
                    var tag = TagStore.newTag(at: SIMD3(top.x, top.y, top.z), anchorObjectId: objectId)
                    tag.label = typed
                    replace(tag)
                }
                self.rundownCard?.answered("Confirmed: \(typed).", stillAsking: false)
            })
            present(alert, animated: true)
        }
    }

    // MARK: - Tags

    @objc private func addTagTapped() {
        addTagMode.toggle()
        pickMode = .none
        tagButton.configuration?.baseBackgroundColor = addTagMode ? .systemGreen : TagLayer.pinColor
        tagButton.configuration?.title = addTagMode ? "Tap the model…" : "＋ Tag"
        hintLabel.text = addTagMode ? "  Tap an object (or the floor) to drop a pin.  "
                                    : "  Pinch to scale, twist with two fingers to rotate, drag to move. Walk around it.  "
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
        addTagTapped()                                        // leave add mode (one pin per tap on the button)
        edit(tag, isNew: true)
    }

    private func editTagIfTapped(at screenPoint: CGPoint) {
        guard let (o, d) = roomRay(at: screenPoint) else { return }
        let hit = tags.filter { !$0.isRejected }.compactMap { tag -> (Float, Tag)? in
            // the ball sits 0.45 m above the tag's point; accept taps near the whole pin
            let center = tag.position + SIMD3(0, 0.35, 0)
            return RayMath.hitSphere(origin: o, direction: d, center: center, radius: 0.4).map { ($0, tag) }
        }.min { $0.0 < $1.0 }
        if let (_, tag) = hit {
            if tag.isPending { review([tag]) } else { edit(tag, isNew: false) }
        }
    }

    private func edit(_ tag: Tag, isNew: Bool) {
        let alert = UIAlertController(title: isNew ? "New tag" : "Edit tag", message: nil, preferredStyle: .alert)
        alert.addTextField { $0.text = tag.label; $0.placeholder = "Label (e.g. Drum, Door 2)"; $0.autocapitalizationType = .sentences }
        alert.addTextField { $0.text = tag.note; $0.placeholder = "Notes"; $0.autocapitalizationType = .sentences }
        // Saves the text fields (and optionally flips "route avoids this"), then redraws and re-plans if a route is showing
        func apply(_ alert: UIAlertController?, toggleBlock: Bool, size: Float? = nil) {
            guard let fields = alert?.textFields, let i = tags.firstIndex(where: { $0.id == tag.id }) else { return }
            tags[i].label = fields[0].text ?? ""
            tags[i].note = fields[1].text ?? ""
            if let size { tags[i].blocksRoute = true; tags[i].avoidSize = size }      // turn avoiding on / change its size
            else if toggleBlock { tags[i].blocksRoute = false }                       // turn it off
            tags[i].updatedAt = ISO8601DateFormatter().string(from: Date())
            saveTags()
            if toggleBlock || size != nil, routeAnimation != nil { suggestRouteTapped() }        // the new obstacle changes the route
        }
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in apply(alert, toggleBlock: false) })
        // Avoid area sizes. The current one is marked; picking another changes it, "Stop avoiding" turns it off.
        for (name, size) in [("Small 0.8 m", Float(0.8)), ("Medium 1.6 m", 1.6), ("Large 3 m", 3.0)] {
            let current = tag.blocksRoute && abs(tag.avoidSize - size) < 0.01
            alert.addAction(UIAlertAction(title: (current ? "✓ " : "") + "Route avoids this: " + name, style: .default) { [weak alert] _ in
                apply(alert, toggleBlock: true, size: size)
            })
        }
        if tag.blocksRoute {
            alert.addAction(UIAlertAction(title: "Stop route avoiding this", style: .default) { [weak alert] _ in apply(alert, toggleBlock: true) })
        }
        if !isNew {
            alert.addAction(UIAlertAction(title: "Delete", style: .destructive) { [weak self] _ in
                if tag.source == "ai", let i = self?.tags.firstIndex(where: { $0.id == tag.id }) {
                    self?.tags[i] = AutoLabel.reject(tag)          // remembered, so it isn't suggested again
                } else {
                    self?.tags.removeAll { $0.id == tag.id }
                }
                self?.saveTags()
            })
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in
            if isNew { self?.tags.removeAll { $0.id == tag.id }; self?.saveTags() }       // cancelling a new tag throws it away
        })
        present(alert, animated: true)
    }

    /// Turns each tag label to face the camera, around the vertical axis only (so it stays upright).
    /// (RealityKit has a BillboardComponent, but only on iOS 18+; this works on 17 too.)
    private func faceLabels() {
        guard let layer = roomContent?.findEntity(named: TagLayer.layerName), layer.isEnabled else { return }
        let camera = arView.cameraTransform.translation
        for pin in layer.children {
            guard let holder = pin.findEntity(named: TagLayer.labelName) else { continue }
            let toCamera = camera - holder.position(relativeTo: nil)
            let flat = SIMD2(toCamera.x, toCamera.z)
            guard simd_length(flat) > 1e-5 else { continue }
            // a rotation about y that turns the label's front (+z) toward the camera
            holder.setOrientation(simd_quatf(angle: atan2(flat.x, flat.y), axis: SIMD3(0, 1, 0)), relativeTo: nil)
        }
    }

    private func saveTags() {
        do { try TagStore.save(tags, to: scan.url.appendingPathComponent("tags.json")) }
        catch { print("⚠️ Could not save tags.json: \(error)") }
        updateLabelsItem()
        rebuildTagLayer()
    }

    private func rebuildTagLayer() {
        guard let roomContent else { return }
        roomContent.findEntity(named: TagLayer.layerName)?.removeFromParent()
        let layer = TagLayer.make(tags, floorY: RoomModelBuilder.floorY(of: room))
        layer.isEnabled = isOn("Tags")
        roomContent.addChild(layer)
    }

    // MARK: - Suggest route

    private func setupRouteUI() {
        var config = UIButton.Configuration.filled()
        config.title = "Suggest route"
        config.baseBackgroundColor = RouteLayer.routeColor
        config.baseForegroundColor = .white
        config.cornerStyle = .capsule
        routeButton.configuration = config
        routeButton.isHidden = true
        routeButton.addTarget(self, action: #selector(suggestRouteTapped), for: .touchUpInside)
        routeButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(routeButton)

        for (button, title, action) in [(startButton, "Set start", #selector(setStartTapped)), (objectiveButton, "Set objective", #selector(setObjectiveTapped))] {
            var c = UIButton.Configuration.tinted()
            c.title = title
            c.baseBackgroundColor = RouteLayer.routeColor
            c.baseForegroundColor = .white
            c.cornerStyle = .capsule
            c.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = .systemFont(ofSize: 13, weight: .semibold); return a }
            button.configuration = c
            button.isHidden = true
            button.addTarget(self, action: action, for: .touchUpInside)
            button.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(button)
        }
        NSLayoutConstraint.activate([
            startButton.trailingAnchor.constraint(equalTo: routeButton.leadingAnchor, constant: -8),
            startButton.centerYAnchor.constraint(equalTo: routeButton.centerYAnchor),
            objectiveButton.leadingAnchor.constraint(equalTo: routeButton.trailingAnchor, constant: 8),
            objectiveButton.centerYAnchor.constraint(equalTo: routeButton.centerYAnchor),
        ])

        routeLabel.numberOfLines = 0
        routeLabel.textAlignment = .center
        routeLabel.textColor = .white
        routeLabel.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        routeLabel.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        routeLabel.layer.cornerRadius = 10
        routeLabel.clipsToBounds = true
        routeLabel.isHidden = true
        routeLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(routeLabel)

        NSLayoutConstraint.activate([
            routeButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            routeButton.bottomAnchor.constraint(equalTo: hintLabel.topAnchor, constant: -10),
            routeLabel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            routeLabel.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            routeLabel.bottomAnchor.constraint(equalTo: routeButton.topAnchor, constant: -8),
        ])
    }

    @objc private func setStartTapped() { beginPick(.start) }
    @objc private func setObjectiveTapped() { beginPick(.objective) }

    private func beginPick(_ mode: PickMode) {
        editedAnchors = nil                                 // a new start or objective = a fresh automatic route
        editedFollowsDrawing = false
        pickMode = (pickMode == mode) ? .none : mode        // tapping the button again cancels
        startButton.configuration?.baseBackgroundColor = pickMode == .start ? .systemOrange : RouteLayer.routeColor
        objectiveButton.configuration?.baseBackgroundColor = pickMode == .objective ? .systemOrange : RouteLayer.routeColor
        hintLabel.text = pickMode == .none ? "  Pinch to scale, twist with two fingers to rotate, drag to move. Walk around it.  "
            : "  Tap the floor of the model to set the \(pickMode == .start ? "start" : "objective").  "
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
        let spot = SIMD2(local.x, local.z)
        if pickMode == .start { chosenEntry = spot } else { chosenObjective = spot }
        pickMode = .none
        startButton.configuration?.baseBackgroundColor = RouteLayer.routeColor
        objectiveButton.configuration?.baseBackgroundColor = RouteLayer.routeColor
        hintLabel.text = "  Pinch to scale, twist with two fingers to rotate, drag to move. Walk around it.  "
        suggestRouteTapped()                                 // re-plan and redraw with the new point
    }

    /// Plans (the router, Router.swift) and draws the route. Tapping again replays it.
    @objc private func suggestRouteTapped() {
        guard let survey else { return }
        routeLabel.isHidden = true
        guard let (plan, grid) = RouteLayer.plan(scan: scan, survey: survey, entry: chosenEntry, objective: chosenObjective, tags: tags,
                                                 anchors: editedAnchors, objectiveAnchor: editedObjectiveAnchor, followStraight: editedFollowsDrawing) else {
            clearRouteDrawing()
            routeLabel.text = "  No route found (the hottest spot can't be reached from the survey start).  "
            routeLabel.isHidden = rundownCard != nil
            return
        }
        showRoute(plan, grid, animate: true)
    }

    private func clearRouteDrawing() {
        routeAnimation?.stop()
        routeAnimation?.root.removeFromParent()
        roomContent?.findEntity(named: "RouteHandles")?.removeFromParent()
        routeAnimation = nil
    }

    /// Draws a route (animated, or all at once while dragging), saves route.json, and fills in the dose label.
    private func showRoute(_ plan: RoutePlan, _ grid: RouteGrid, animate: Bool) {
        guard let roomContent else { return }
        clearRouteDrawing()
        currentPlan = plan
        currentGrid = grid
        let floorY = RoomModelBuilder.floorY(of: room)

        let file = RouteFile(plan: plan, settings: grid.settings, floorY: floorY,
                             avoidedTags: tags.filter { $0.blocksRoute }.map { $0.id }, edited: editedAnchors != nil, followsDrawing: editedFollowsDrawing)
        do { try SurveyFiles.writeJSON(file, to: scan.url.appendingPathComponent("route.json")) }
        catch { print("⚠️ Could not save route.json: \(error)") }

        let animation = RouteLayer.Animation(plan: plan, grid: grid.heat, floorY: floorY)
        let text = RouteLayer.summary(plan, settings: grid.settings)
        let finished = { [weak self] in
            guard let self, self.currentPlan != nil else { return }
            self.routeLabel.text = "  " + text.replacingOccurrences(of: "\n", with: "\n  ") + "  "
            self.routeLabel.isHidden = self.rundownCard != nil
            self.routeButton.configuration?.title = "Replay route"
            self.routeButton.isEnabled = true
            let handles = RouteLayer.makeHandles(plan: plan, floorY: floorY)
            handles.isEnabled = self.isOn("Route") && self.rundownCard == nil
            roomContent.addChild(handles)
        }
        animation.onFinish = finished
        roomContent.addChild(animation.root)
        animation.root.isEnabled = isOn("Route")
        routeAnimation = animation
        if animate {
            routeButton.isEnabled = false          // not while it is drawing
            animation.play()
        } else {
            animation.showAll()
            finished()
        }
    }

    // MARK: - Drawing a route with a finger

    @objc private func drawTapped() {
        drawMode.toggle()
        addTagMode = false
        pickMode = .none
        rootGestures.forEach { $0.isEnabled = !drawMode }                  // no sliding or turning the model while drawing
        drawButton.configuration?.baseBackgroundColor = drawMode ? .systemGreen : RouteLayer.routeColor
        drawButton.configuration?.title = drawMode ? "Drawing…  tap to cancel" : "✎ Draw route"
        roomContent?.findEntity(named: "DrawPreview")?.removeFromParent()
        drawStroke = []
        hintLabel.text = drawMode ? "  Drag your finger across the model's floor: start where you enter, end at the objective.  "
                                  : "  Pinch to scale, twist with two fingers to rotate, drag to move. Walk around it.  "
    }

    @objc private func handleDrawPan(_ g: UIPanGestureRecognizer) {
        guard drawMode else { return }
        switch g.state {
        case .began, .changed:
            guard let spot = floorSpot(at: g.location(in: arView)) else { return }
            if let last = drawStroke.last, simd_distance(last, spot) < 0.1 { return }          // a point every 10 cm is plenty
            drawStroke.append(spot)
            showDrawPreview()
        case .ended:
            finishDrawing()
        case .cancelled, .failed:
            drawStroke = []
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
              let (_, grid) = RouteLayer.plan(scan: scan, survey: survey, tags: tags) else { drawTapped(); return }
        let key = grid.cleanSketch(stroke)
        guard key.count >= 2 else { drawTapped(); return }
        editedAnchors = key + key.dropLast().reversed()      // walk the drawn path, then retrace it back (never a new path that crosses it)
        editedFollowsDrawing = true
        editedObjectiveAnchor = key.count - 1
        drawTapped()                                         // leave draw mode (turns the model's gestures back on)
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
            rootGestures.forEach { $0.isEnabled = false }                                 // the model must not slide while dragging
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
            rootGestures.forEach { $0.isEnabled = true }
            dragAnchor = nil
        default: break
        }
    }

    // MARK: - Hint label

    private func setupHint() {
        hintLabel.numberOfLines = 0
        hintLabel.textAlignment = .center
        hintLabel.textColor = .white
        hintLabel.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        hintLabel.font = .preferredFont(forTextStyle: .callout)
        hintLabel.layer.cornerRadius = 10
        hintLabel.clipsToBounds = true
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hintLabel)
        NSLayoutConstraint.activate([
            hintLabel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            hintLabel.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            hintLabel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
        ])
    }

    private func updateHint(placed: Bool) {
        hintLabel.text = placed
            ? "  Pinch to scale, twist with two fingers to rotate, drag to move. Walk around it.  "
            : "  Move the phone slowly to find a floor or table, then tap to place the model.  "
    }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        UIFont.systemFont(ofSize: pointSize, weight: weight)
    }
}
