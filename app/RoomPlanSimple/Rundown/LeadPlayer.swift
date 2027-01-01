/*
Scan-to-Plan addition: "Lead the team" (training).

A trainer picks an objective, the team gets briefed, and then you lead two people through the scanned room by talking to them.

    set up (Mission.swift)  ->  briefing: teaches, then lets you try  ->  lead  ->  how it went  ->  look back (LeadSession.swift)

    you talk or type  ->  CrewOrders.swift understands it, or Qwen on your Mac if it's messy  ->  they repeat it  ->  they walk  ->  they report

A source is hidden in one of the objects. Three people, three characters:
    Enrico   has the meter     goes exactly where he's told, by the SHORTEST way, even through high radiation
    Leona    has the tongs     asks why, and asks again when nobody has measured yet or it read high
    Richard  has the container impatient: suggests shortcuts and gets restless. His shortcuts are real ones, but not always good ones
Tap the floor to draw a path. A trainer next to you can mark moments, spring a surprise, or speak as one of the team.
You don't see the radiation. Enrico leaves dots in the color of what his meter showed, so the floor fills in as he goes.
Everything they say is written here, with real places and numbers filled in. SIMULATED, and practice only.
*/

import RealityKit
import RoomPlan
import UIKit
import simd

@MainActor final class LeadPlayer: RoomPlayer {
    let card = PlanCard(), stageRoot = Entity()
    var onClose: (() -> Void)?

    private enum Phase { case setup, briefing, lead, done, review }
    private enum Asked {
        case which(String, String)                          // "chair", and the order with "%" where its name goes
        case why(Teammate, String, isAnswer: Bool)          // they want your reason first
        case sure(Teammate, [CrewOrder])
        case shortcut(Teammate, SIMD2<Float>)               // yes = straight there, no = along your path
        case open(Teammate, byOrder: Bool = false)          // anything you say is an answer. byOrder = so is a new order
    }

    private var phase = Phase.setup, mission = Mission(), note = ""
    private let enrico: Teammate, leona: Teammate, richard: Teammate
    private var crew: [Teammate] { [enrico, leona, richard] }
    private var places: [CrewPlace]
    private let blueprint: TeamFacts.Blueprint
    private let heat: HeatMapGrid, grid: RouteGrid, room: RoomLayout, reachable: [Bool], ground: CrewFloor
    private let door: SIMD2<Float>, leonaSpot: SIMD2<Float>, richardSpot: SIMD2<Float>, containerStart: SIMD2<Float>, hazards: [String], folder: URL
    private var containerSpot: SIMD2<Float> { didSet { if let k = places.firstIndex(where: { $0.kind == "Container" }) { places[k] = CrewPlace(kind: "Container", number: nil, spot: containerSpot) } } }
    private var hidden: HiddenSource, answer = "", lastAnswer = ""
    private let ball = PlanFigures.source(), box3D = PlanFigures.container()
    private let trail = Entity(), marker = Entity(), signs = Entity(), pathLayer = Entity(), reveal = Entity()
    private let talk = TalkLog(), status = PlanCard.text("", .footnote, color: .lightGray), pathRow = UIStackView()
    let panel = TeamStatusPanel(people: 3)                  // top right corner: who is doing what, and how close to the limit
    private var box: AskBox!

    private var session = LeadSession(), clock = 0.0, lastSpoke = 0.0, askedText = "", alreadyAsked: Set<String> = []
    private var surprisedAt: (moment: Int, t: Double)?
    private var diary: PlayLog?                             // what you said and what came of it, as text
    private var replay = 0.0, replayEnd = 0.0, page = 0, isDragging = false
    private lazy var clearPath = PlanCard.symbol("eraser", "Clear the path") { [weak self] in self?.path = []; self?.drawPath() }
    private let slider = UISlider(), replayText = PlanCard.text("", .subheadline)
    private var asked: Asked?, thinking: Task<Void, Never>?, spokenTo: Teammate, lastPlace: String?
    private var plan = ""                                   // your plan as the AI remembers it
    private var memory = TeamMemory()                       // Layer 3: short notes kept per room across rounds
    private var noAIUntil = 0.0, toldQuietly = 0            // the Mac didn't answer: plain words for a minute. Readings they already spoke up about
    private var path: [SIMD2<Float>] = [], lastDot: SIMD2<Float>?
    private var readings = 0, wrongTries = 0, reasons: [(place: String, why: String)] = [], explained: Set<String> = []
    private var known: [LeadSession.Reading] { session.readings }
    private var stops: [TeamFacts.Stop] = []                // where Enrico stopped to read the meter
    private var lastTick = CACurrentMediaTime(), waveFrom: Double?, waves: [String: Double] = [:], demoReading = false
    private static let mutedKey = "rundownMuted"            // the same switch as the Rundown's
    private var muted = UserDefaults.standard.bool(forKey: mutedKey), hasVoice = false, line = ""
    private lazy var soundButton = PlanCard.symbol("speaker.wave.2.fill", "Sound") { [weak self] in
        guard let self else { return }
        self.muted.toggle()
        UserDefaults.standard.set(self.muted, forKey: Self.mutedKey)
        self.showSound(!self.muted)
        if self.phase != .setup, self.phase != .briefing { if self.muted { Narrator.shared.stop() }; return }
        self.tell(self.line)                                                // on again: they repeat it
    }

    private static let near: Float = 1.2                    // naming the thing right next to it counts too, m
    private static let tongs: Float = 1.1                   // how far they reach, m
    private static let pickUp = 3.0                         // s
    private var empty: [String] = [], noWay: [String] = []  // where Leona found nothing, and what nobody could walk up to
    private static let sameSpot = TeamFacts.sameSpot        // closer than this he'd read the same number again, m
    private static let questionable = 500.0                 // µSv/h: Leona asks before she walks through this

    init?(scan folder: URL, objects: [ScannedObject], tags: [Tag], equipment: [EquipmentPlacement], floorY: Float, door from: SIMD2<Float>) {
        guard let heat = try? SurveyFiles.readJSON(HeatMapGrid.self, from: folder.appendingPathComponent("heatmap.json")),
              let layout = try? RoomLayout.load(from: folder.appendingPathComponent("room.json")) else { return nil }
        // Only the floor of the scan's own map is used. The router avoids radiation; without any on its map, it finds the shortest way
        let blank = HeatMapGrid(originX: heat.originX, originZ: heat.originZ, resolution: heat.resolution, width: heat.width, height: heat.height, unit: heat.unit,
                                values: heat.values.map { _ in 0 }, uncertainty: heat.uncertainty.map { _ in 0 }, inside: heat.inside)
        let grid = RouteGrid(heat: blank, room: layout.avoiding(equipment))
        guard let cell = grid.nearestFreeCell(to: from) else { return nil }
        let start = blank.cellCenter(col: cell.col, row: cell.row), canReach = grid.reachable(from: cell)
        let floor = canReach.indices.filter { canReach[$0] }.map { blank.cellCenter(col: $0 % grid.width, row: $0 / grid.width) }
        func spot(_ away: Float, from others: [SIMD2<Float>]) -> SIMD2<Float> {
            floor.filter { p in others.allSatisfy { simd_distance($0, p) >= away } }.min { simd_distance($0, start) < simd_distance($1, start) } ?? start
        }
        self.folder = folder; self.heat = blank; self.grid = grid; room = layout; door = start; reachable = canReach
        ground = CrewFloor(grid: grid, room: layout.avoiding(equipment), reachable: canReach)
        containerStart = spot(0.8, from: [start]); containerSpot = containerStart
        leonaSpot = spot(0.7, from: [start, containerStart])
        richardSpot = spot(0.7, from: [start, containerStart, leonaSpot])
        enrico = Teammate("Enrico", .surveyor, color: PlanStage.stripes[1], at: start)
        leona = Teammate("Leona", .extractor, color: PlanStage.stripes[2], at: leonaSpot)
        richard = Teammate("Richard", .hauler, color: PlanStage.stripes[0], at: richardSpot)
        spokenTo = enrico
        hidden = HiddenSource(at: [start.x, 1, start.y], room: layout, isShut: true)
        hazards = Array(Set(tags.filter { $0.blocksRoute && !$0.isPending && !$0.isRejected && !$0.label.isEmpty }.map(\.label))).sorted()

        // Everything gets the name you call it by, with a sign. Several of a kind are numbered, the closest to the door is 1
        var found: [String: [ScannedObject]] = [:], places = [CrewPlace(kind: "Door", number: nil, spot: start)]
        for o in objects {
            let label = RoomFacts.identity(of: o, tags: tags).name ?? (o.category == "storage" ? "Storage" : o.category)
            found[label.prefix(1).uppercased() + label.dropFirst(), default: []].append(o)
        }
        var sizes: [String: String] = [:]
        for (kind, all) in found.sorted(by: { $0.key < $1.key }) {
            let near = all.map { (o: $0, spot: SIMD2($0.center.x, $0.center.z)) }.sorted { simd_distance($0.spot, start) < simd_distance($1.spot, start) }
            for (k, thing) in near.enumerated() {
                let place = CrewPlace(kind: kind, number: near.count > 1 ? k + 1 : nil, spot: thing.spot)
                places.append(place)
                let s = thing.o.size
                if max(s.x, s.z) >= 1.4 || s.y >= 1.4 { sizes[place.name] = "large" }
                else if max(s.x, max(s.y, s.z)) <= 0.6 { sizes[place.name] = "small" }
                let sign = TagLayer.sign(place.name, "", UIColor(white: 0.15, alpha: 1))
                sign.position = [thing.spot.x, thing.o.center.y + thing.o.size.y / 2 - floorY + 0.25, thing.spot.y]
                signs.addChild(sign)
            }
        }
        let allPlaces = places + [CrewPlace(kind: "Container", number: nil, spot: containerStart)]
        self.places = allPlaces
        let floorMap = ground
        let blocked = Set(allPlaces.filter { !["Door", "Container"].contains($0.kind) && floorMap.standing(by: $0.spot) == nil }.map(\.name))
        self.blueprint = TeamFacts.Blueprint(places: allPlaces, room: layout, blocked: blocked, sizes: sizes)
        self.memory = TeamMemory.load(from: TeamMemory.file(for: folder))

        stageRoot.name = PlanStage.name
        stageRoot.position.y = floorY
        for k in 0..<20 {                                                   // a ring where someone is going
            let a = Float(k) / 20 * 2 * .pi, dash = EquipmentModels.box([0.11, 0.03, 0.06], at: [cos(a) * 0.32, 0.04, sin(a) * 0.32], PlanStage.stripes[1])
            dash.orientation = simd_quatf(angle: -a + .pi / 2, axis: [0, 1, 0])
            marker.addChild(dash)
        }
        marker.isEnabled = false; ball.isEnabled = false
        for (i, halo) in ball.children.enumerated() { if let halo = halo as? ModelEntity { RoomModelBuilder.setDrawOrder(halo, 100_010 + Int32(i)) } }
        box3D.root.position = [containerSpot.x, 0, containerSpot.y]; box3D.lid.position = [0, 0.62, 0]
        for e in [reveal, trail, pathLayer, marker, signs, ball, box3D.root] + crew.flatMap({ [$0.figure.root, $0.figure.poleEntity] }) { stageRoot.addChild(e) }

        slider.accessibilityLabel = "Moment in the round"
        slider.addAction(UIAction { [weak self] _ in guard let self else { return }; self.isDragging = true; self.replay = Double(self.slider.value); self.replayEnd = self.replay }, for: .valueChanged)
        slider.addAction(UIAction { [weak self] _ in guard let self else { return }; self.isDragging = false; self.replayEnd = self.session.length }, for: [.touchUpInside, .touchUpOutside, .touchCancel])
        box = AskBox(placeholder: "Try: Enrico, go to \((places.last?.said ?? "the door"))", wide: true) { [weak self] in self?.heard($0) }
        box.beforeListening = { Narrator.shared.pause(then: $0) }           // the microphone needs the sound to itself
        box.afterListening = { [weak self] in if self?.hasVoice == true { Narrator.shared.begin() } }
        let names = crew.map(\.name) + self.places.map(\.name)
        box.names = { names }
        showSetup()
    }

    private func close() { if phase == .lead { jot("CLOSED", "in the middle of the round") }; thinking?.cancel(); box.stop(); hush(); onClose?() }

    // MARK: Voices. Poppy says what the card says: hello, then the briefing. Once you lead you hear the team, each with their own voice

    /// How tall they stand on the card, in points. Smaller when there's something to watch in the room
    var poppyTall: CGFloat { phase == .setup || (phase == .briefing && !demoReading) ? 150 : phase == .briefing ? 96 : 64 }
    var voice: Float? { phase == .setup || phase == .briefing ? Narrator.shared.loudness : nil }     // after that it's the team you hear

    func start() {
        turnOnVoice()
        tell("Hi, I'm Poppy. Welcome to training. Pick what you want to practice, and I'll brief you.")
    }

    private func turnOnVoice() {
        Narrator.shared.begin()
        Narrator.shared.onFail = { [weak self] in self?.showSound(false) }
        Narrator.shared.onWord = { [weak self] word in                      // whoever they introduce waves at their own name
            guard let self, self.waveFrom != nil, let m = self.crew.first(where: { word.hasPrefix($0.name) }) else { return }
            self.waves[m.name] = CACurrentMediaTime()
        }
        hasVoice = true
    }

    /// Gives the sound back when training closes
    func hush() {
        guard hasVoice else { return }
        hasVoice = false; line = ""
        Narrator.shared.end()
    }

    private func tell(_ s: String) {
        line = s
        if !hasVoice { turnOnVoice() }
        if muted { Narrator.shared.stop() } else { Narrator.shared.say(RundownStep(text: s, target: .none).spoken) }
    }

    private func showSound(_ on: Bool) { soundButton.configuration?.image = UIImage(systemName: on ? "speaker.wave.2.fill" : "speaker.slash.fill") }

    private func header(_ title: String) -> UIView {
        let row = PlanCard.header(title) { [weak self] in self?.close() }
        (row as? UIStackView)?.insertArrangedSubview(soundButton, at: 1)
        showSound(!muted)
        return row
    }

    // MARK: 1. Set up

    /// Things it can be hidden in: you can walk up to them, and not right at the door
    /// Bringing it out has to be possible, with some room for a mistake
    private var hidingPlaces: [CrewPlace] {
        if mission.goal != .bringOut { return allHidingPlaces }
        return allHidingPlaces.filter { (least[$0.name] ?? .infinity) <= mission.limit * 0.8 }
    }

    private lazy var least = Dictionary(uniqueKeysWithValues: allHidingPlaces.map { ($0.name, leastDose($0)) })

    private var allHidingPlaces: [CrewPlace] {
        let far = places.filter { !["Door", "Container"].contains($0.kind) && simd_distance($0.spot, door) > 2.5 && standing(by: $0.spot) != nil }
        return far.isEmpty ? places.filter { !["Door", "Container"].contains($0.kind) && standing(by: $0.spot) != nil } : far
    }

    private func showSetup() {
        phase = .setup
        signs.isEnabled = true
        if let hiding = mission.hiding, !hidingPlaces.contains(where: { $0.name == hiding }) { mission.hiding = nil }     // too far for this limit
        func menu(_ title: String, _ options: [(String, () -> Void)]) -> UIButton {
            let b = PlanCard.button(title, "chevron.up.chevron.down") {}
            b.menu = UIMenu(children: options.map { option in UIAction(title: option.0) { [weak self] _ in option.1(); self?.showSetup() } })
            b.showsMenuAsPrimaryAction = true
            return b
        }
        let field = UITextField()
        field.attributedPlaceholder = NSAttributedString(string: "Anything they should know? (optional)", attributes: [.foregroundColor: UIColor.lightGray])
        field.text = note; field.textColor = .white; field.font = .preferredFont(forTextStyle: .body); field.returnKeyType = .done
        field.backgroundColor = UIColor.white.withAlphaComponent(0.16); field.layer.cornerRadius = 12
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1)); field.leftViewMode = .always
        field.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        field.addAction(UIAction { [weak self] a in self?.note = (a.sender as? UITextField)?.text ?? "" }, for: .editingChanged)
        field.addAction(UIAction { a in (a.sender as? UITextField)?.resignFirstResponder() }, for: .primaryActionTriggered)
        card.fill([
            header("Set up the training"),
            menu(mission.goal.title, Mission.Goal.allCases.map { g in (g.title, { [weak self] in self?.mission.goal = g }) }),
            menu("Hidden: \(mission.hiding ?? "surprise me")", [("Surprise me", { [weak self] in self?.mission.hiding = nil })] + hidingPlaces.map { p in (p.name, { [weak self] in self?.mission.hiding = p.name }) }),
            menu("Limit: \(DoseWords.whole(mission.limit)) µSv each", [30.0, 50, 100].map { v in ("\(DoseWords.whole(v)) µSv each", { [weak self] in self?.mission.limit = v }) }),
            field,
            PlanCard.button("Start the briefing", main: true) { [weak self] in self?.brief(0) },
        ] + pastRounds())
    }

    /// "Look back at an old round", if there is one
    private func pastRounds() -> [UIView] {
        let files = LeadSession.saved(for: folder).prefix(8)
        guard !files.isEmpty else { return [] }
        let b = PlanCard.button("Look back at an old round", "clock.arrow.circlepath") {}
        b.menu = UIMenu(children: files.compactMap { url in
            guard let seconds = Double(url.deletingPathExtension().lastPathComponent) else { return nil }
            return UIAction(title: Date(timeIntervalSince1970: seconds).formatted(date: .abbreviated, time: .shortened)) { [weak self] _ in
                guard let self, let old = LeadSession.load(url), old.frames.first?.people.count == self.crew.count else { return }
                self.session = old; self.answer = old.answer; self.mission.goal = old.goal; self.mission.limit = old.limit
                self.showRadiation(); self.review(0)
            }
        })
        b.showsMenuAsPrimaryAction = true
        return [b]
    }

    // MARK: 2. Briefing: shows it first, then lets you use it

    private func brief(_ page: Int) {
        phase = .briefing
        let titles = ["Your job", "This room", "Distance", "Walls", "Two numbers", "Your team", "How to lead"]
        guard page < titles.count else { startLeading(); return }
        demoReading = false; ball.isEnabled = false; signs.isEnabled = page < 2 || page > 3
        hidden.isShut = true; waveFrom = nil; waves = [:]
        for m in crew { m.clear(); m.dose = 0 }
        lineUp(); for m in [leona, richard] { m.figure.root.isEnabled = page != 2 && page != 3 }

        let next = PlanCard.button(page == titles.count - 1 ? "Start" : "Next", main: true) { [weak self] in self?.brief(page + 1) }
        var saying: [String] = []
        /// What's written is also what Poppy says
        func show(_ rows: [UIView]) {
            card.fill([header("Briefing \(page + 1) of \(titles.count): \(titles[page])")] + rows)
            tell(saying.joined(separator: " ")); saying = []
        }
        func words(_ s: String) -> UILabel { saying.append(s); return PlanCard.text(s, .body) }
        /// One question about what you just saw. Both answers explain, and either way you go on
        func check(_ question: String, right: String, wrong: String, yes: String, no: String, rightFirst: Bool) {
            func answer(_ s: String) { show([words(s), next]) }
            let a = PlanCard.button(right) { answer(yes) }, b = PlanCard.button(wrong) { answer(no) }
            show([words("Your turn. " + question)] + (rightFirst ? [a, b] : [b, a]))
        }

        switch page {
        case 0:
            show([words(mission.goal == .practice ? "Lead your team through this room. Something radioactive is hidden in one of the things in here. How far you go is up to you: end the round whenever you want." : mission.goal == .find
                        ? "Something radioactive is hidden in one of the things in this room. Send your team in, work out where it is, and tell them."
                        : "Something radioactive is hidden in one of the things in this room. Work out where it is, then have it brought to the blue container by the door."),
                  words("Nobody may take more than \(DoseWords.whole(mission.limit)) µSv. The less, the better. Keep an eye on the top right corner: it turns yellow at half the limit, and red when someone gets close to it."),
                  next, PlanCard.button("Skip the briefing") { [weak self] in self?.startLeading() }])
        case 1:
            let things = places.count - 2
            show([words("The team starts at the door. There are \(things) things in here, each with a sign. Use the name on the sign, so they know exactly which one you mean."),
                  hazards.isEmpty ? nil : words("Marked as a hazard in this scan: \(hazards.joined(separator: ", ")). They walk around it."),
                  note.trimmingCharacters(in: .whitespaces).isEmpty ? nil : words("From your trainer: \(note)"), next].compactMap { $0 })
        case 2:
            guard let demo = distanceDemo() else { brief(page + 1); return }
            put(demo.source); enrico.at = demo.far; face(demo.source)
            show([words("The glowing ball is only an example. Enrico stands 2 m from it. His meter is in the top right corner. Watch it when he halves the distance."),
                  PlanCard.button("Halve the distance", main: true) { [weak self] in
                      guard let self else { return }
                      self.enrico.steps = [.walk([demo.far, demo.near], "")]; self.enrico.next = 1
                      show([words("Half the distance, four times the reading. It works the other way too: step back and it drops fast."),
                            PlanCard.button("Next", main: true) {
                                check("His meter says 400. He should be somewhere that reads about 100. How far back?", right: "Twice as far away", wrong: "Four times as far away",
                                      yes: "Yes. Twice the distance, a quarter of the reading: 400 becomes 100.",
                                      no: "Twice is enough. Twice the distance is a quarter of the reading, so 400 becomes 100. Four times as far would be 25.", rightFirst: false)
                            }])
                  }])
        case 3:
            let stopped = Int(((1 - WallAssumption.transmissionPerWall) * 100).rounded())
            let ask = {
                check("Enrico reads low, but there's a wall right next to him. What now?", right: "Also measure on the other side", wrong: "Cross this area off",
                      yes: "Yes. The wall may be hiding it. A low reading only tells you about that spot.",
                      no: "Careful: the wall may be hiding it. A low reading only tells you about that spot, so measure on the other side too.", rightFirst: true)
            }
            guard let demo = wallDemo() else {
                show([words("A wall here stops about \(stopped)% of it. So a low reading can mean it's far away, or that it's behind a wall."), PlanCard.button("Next", main: true, ask)]); return
            }
            put(demo.source); enrico.at = demo.open; face(demo.source)
            show([words("Same example. Nothing is between Enrico and the ball."),
                  PlanCard.button("Put him behind the wall", main: true) { [weak self] in
                      guard let self else { return }
                      self.enrico.at = demo.behind; self.face(demo.source)
                      show([words("Just as close, but the wall stops about \(stopped)% of it. So low can mean far away, or behind a wall."), PlanCard.button("Next", main: true, ask)])
                  }])
        case 4:
            show([words("You'll hear two numbers. The reading is how strong the radiation is where Enrico stands, per hour. Use it to find the source: a higher reading usually means he's closer."),
                  words("The dose is how much someone has taken so far. It's in the top right corner, next to the limit of \(DoseWords.whole(mission.limit)). Use it to keep them safe: it only goes up."),
                  words("Think of a car. The reading is the speed, the dose is how far you've driven."),
                  PlanCard.button("Next", main: true) { [weak self] in
                      guard let self else { return }
                      let example = 300.0
                      show([words("Enrico sums up each reading in one word."),
                            words("Low: up to \(DoseWords.whole(DoseWords.medium)) an hour. Medium: up to \(DoseWords.whole(DoseWords.high)). Don't stay longer than you need. High: above that. Get out fast."),
                            words("For example, at \(DoseWords.whole(example)) an hour someone reaches your limit in \(TeamFacts.time(left: self.mission.limit, at: example)). While they walk or work, this exercise counts the dose ten times faster, so your choices show."), next])
                  }])
        case 5:
            waveFrom = CACurrentMediaTime()
            show([words("Enrico has the meter. He goes exactly where you say, the shortest way, even if it's a bad idea."),
                  words("Leona has the tongs. \(mission.goal == .find ? "She doesn't need them today." : "Only she can bring the source out.") She wants to know why."),
                  words("Richard pushes the container. He's in a hurry and likes shortcuts. You can say no."), next])
        default:
            let say = words("Talk or type. Say who, what and where:")
            saying.append("For example: Enrico, go to \(hidingPlaces.first?.said ?? "the door") and measure it.")
            show([say,
                  PlanCard.text("\"Enrico, go to \(hidingPlaces.first?.said ?? "the door") and measure it\"\n\"Richard, bring the container to \(hidingPlaces.first?.said ?? "the door")\"\n\"Leona, what do you think?\"" + (mission.goal == .find ? "\n\"It's in \(hidingPlaces.last?.said ?? "the oven")\"" : "\n\"Leona, get the source from \(hidingPlaces.last?.said ?? "the oven")\""), .subheadline, color: .lightGray),
                  words("Tap the floor to draw a path, then say \"Enrico, follow the path\". They'll ask you things too. Just answer."), next])
        }
    }

    private func put(_ source: SIMD2<Float>) {
        hidden = HiddenSource(at: [source.x, HiddenSource.chest, source.y], room: room)
        ball.position = hidden.at; ball.isEnabled = true; demoReading = true
    }

    private func face(_ p: SIMD2<Float>) { enrico.facing = simd_normalize(p - enrico.at + SIMD2(1e-4, 0)); enrico.pose(moving: false) }

    private func isFloor(_ p: SIMD2<Float>) -> Bool { grid.cell(of: p).map { reachable[$0.row * grid.width + $0.col] } ?? false }

    private static let ways: [SIMD2<Float>] = (0..<8).map { [cos(Float($0) * .pi / 4), sin(Float($0) * .pi / 4)] }

    private var floorSpots: [SIMD2<Float>] {
        let all = reachable.indices.filter { reachable[$0] }.map { heat.cellCenter(col: $0 % grid.width, row: $0 / grid.width) }
        return all.sorted { simd_distance($0, door) < simd_distance($1, door) }
    }

    /// Two open meters in a line, the closest to the door
    private func distanceDemo() -> (source: SIMD2<Float>, near: SIMD2<Float>, far: SIMD2<Float>)? {
        for s in floorSpots { for w in Self.ways where stride(from: Float(0.2), through: 2, by: 0.2).allSatisfy({ isFloor(s + w * $0) }) && room.wallsCrossed(from: s, to: s + w * 2) == 0 { return (s, s + w, s + w * 2) } }
        return nil
    }

    /// Two spots equally far from the source, one of them behind a wall
    private func wallDemo() -> (source: SIMD2<Float>, open: SIMD2<Float>, behind: SIMD2<Float>)? {
        for s in floorSpots {
            let spots = Self.ways.map { s + $0 * 1.2 }.filter(isFloor)
            if let open = spots.first(where: { room.wallsCrossed(from: s, to: $0) == 0 }), let behind = spots.first(where: { room.wallsCrossed(from: s, to: $0) == 1 }) { return (s, open, behind) }
        }
        return nil
    }

    // MARK: 3. Lead

    private func startLeading() {
        let options = hidingPlaces
        guard let place = options.first(where: { $0.name == mission.hiding }) ?? options.filter({ $0.name != lastAnswer }).randomElement() ?? options.first else {
            card.fill([PlanCard.header("Lead the team") { [weak self] in self?.close() }, PlanCard.text("There's nothing in this room your team can bring out within that limit. Try a higher one.", .body)]); return
        }
        Narrator.shared.stop(); line = ""
        phase = .lead
        answer = place.name; lastAnswer = place.name
        session = LeadSession(title: mission.goal.title, limit: mission.limit, answer: answer, goal: mission.goal)
        clock = 0; lastSpoke = 0; alreadyAsked = []; surprisedAt = nil
        box3D.root.position = [containerStart.x, 0, containerStart.y]
        hidden = HiddenSource(at: [place.spot.x, 0.8, place.spot.y], room: room)
        ball.isEnabled = false; demoReading = false; signs.isEnabled = true; waveFrom = nil
        box3D.lid.position = [0, 0.62, 0]
        for layer in [trail, reveal, pathLayer] { layer.children.removeAll() }
        plan = ""; memory = TeamMemory.load(from: TeamMemory.file(for: folder)); noAIUntil = 0; toldQuietly = 0
        path = []; lastDot = nil; readings = 0; stops = []; empty = []; noWay = []; wrongTries = 0; reasons = []; explained = []; asked = nil; lastPlace = nil; spokenTo = enrico
        for m in crew { m.clear(); m.dose = 0; m.isOut = false; m.isCarrying = false; m.isPushing = false; m.isGone = false; m.overLimit = false; m.warned = false; m.place = nil; m.reaching = nil; m.figure.root.isEnabled = true }
        lineUp()
        diary = PlayLog()
        jot("ROUND", "\(folder.lastPathComponent). Goal: \(mission.goal.title). Limit \(sv(mission.limit)). Hidden in \(answer). Sound \(muted ? "off" : "on"). Mac AI \(MacLink.saved == nil ? "not set up" : "set up")")
        for p in places { jot("PLACE", "\(p.name) at \(spot(p.spot))\(standing(by: p.spot) == nil ? ", can't be reached" : "")") }
        showLead()
        say(richard, "Container's ready.")
        say(enrico, "Meter's on.")
        ask(.open(leona), leona, "Before we go in: what's the plan?")
    }

    private func lineUp() { enrico.at = door; leona.at = leonaSpot; richard.at = richardSpot; containerSpot = containerStart; box3D.root.position = [containerStart.x, 0, containerStart.y] }

    private func showLead() {
        pathRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        pathRow.addArrangedSubview(status)
        clearPath.isHidden = path.isEmpty
        pathRow.addArrangedSubview(clearPath)
        pathRow.alignment = .center
        box.clear()
        talk.show(session.lines)
        let trainer = UIStackView(arrangedSubviews: [
            small("Good call", "hand.thumbsup") { [weak self] in self?.mark(.good) },
            small("Flag", "flag") { [weak self] in self?.mark(.talk) },
            surpriseButton(),
            small("End", "flag.checkered") { [weak self] in self?.finish(found: false, "You ended the round.", ended: true) },
        ])
        trainer.distribution = .fillEqually; trainer.spacing = 6
        card.fill([header(mission.goal.title), talk, pathRow, box, trainer])
        showStatus()
    }

    private func small(_ title: String, _ image: String, _ action: @escaping () -> Void) -> UIButton {
        let b = PlanCard.button(title, image, action)
        b.configuration?.imagePlacement = .top; b.configuration?.imagePadding = 3
        b.configuration?.contentInsets = .init(top: 6, leading: 2, bottom: 6, trailing: 2)
        b.configuration?.attributedTitle = AttributedString(title, attributes: .init([.font: UIFont.preferredFont(forTextStyle: .caption1)]))
        b.configuration?.preferredSymbolConfigurationForImage = .init(textStyle: .footnote)
        return b
    }

    // MARK: The trainer: marks, surprises, and speaking as one of the team

    private func mark(_ kind: LeadSession.Moment.Kind) {
        guard phase == .lead else { return }
        let last = session.lines.last { $0.who == "You" }
        note(kind, last.map { "You said: \"\($0.text)\"" } ?? "Before your first order")
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        pathRow.isHidden = false
        status.text = kind == .good ? "Marked as a good call. You'll see it at the end." : "Flagged. You'll see it at the end."
        statusHeldUntil = CACurrentMediaTime() + 2
    }

    private func note(_ kind: LeadSession.Moment.Kind, _ what: String) { session.moments.append(.init(t: clock, kind: kind, what: what)); jot(kind == .app ? "NOTICED" : kind == .good ? "GOOD CALL" : "FLAG", what) }

    private func surpriseButton() -> UIButton {
        let b = small("Surprise", "bolt") {}
        b.menu = UIMenu(children: [
            UIAction(title: "The alarm goes off") { [weak self] _ in self?.surprise("The alarm went off") { me in
                me.add("Alarm", "The area alarm is going off.")
                me.ask(.open(me.leona, byOrder: true), me.leona, "What do we do? Stay, or get out?")
            } },
            UIAction(title: "Enrico's meter dies") { [weak self] _ in self?.surprise("Enrico's meter died") { me in
                me.session.meterDied = me.clock
                me.say(me.enrico, "My meter just died. The last number may be wrong too.")
            } },
            UIAction(title: "Richard has to leave") { [weak self] _ in self?.surprise("Richard had to leave") { me in me.sendHome(me.richard) } },
            UIAction(title: "Enrico has to leave") { [weak self] _ in self?.surprise("Enrico had to leave") { me in me.sendHome(me.enrico) } },
            UIMenu(title: "Speak as…", image: UIImage(systemName: "text.bubble"), children: crew.map { m in UIAction(title: m.name) { [weak self] _ in self?.speak(as: m) } }),
        ])
        b.showsMenuAsPrimaryAction = true
        return b
    }

    private func surprise(_ what: String, _ happens: (LeadPlayer) -> Void) {
        guard phase == .lead else { return }
        note(.app, what)
        surprisedAt = (session.moments.count - 1, clock)
        happens(self)
    }

    private func sendHome(_ m: Teammate) {
        guard !m.isGone else { return }
        m.isGone = true
        letGo(m); m.clear()
        say(m, "I don't feel right. I have to go out.")
        if let way = way(from: m.at, to: door), way.count > 1 { m.steps = [.walk(way, ""), .out] } else { m.steps = [.out] }
    }

    /// The trainer types it, the teammate says it. For anything we didn't write a line for
    private func speak(as m: Teammate) {
        let alert = UIAlertController(title: "Speak as \(m.name)", message: nil, preferredStyle: .alert)
        alert.addTextField { $0.placeholder = "Can we take the other door?"; $0.autocapitalizationType = .sentences }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Say it", style: .default) { [weak self, weak alert] _ in
            guard let self, self.phase == .lead, let text = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return }
            if text.hasSuffix("?") { self.ask(.open(m), m, text) } else { self.say(m, text) }
        })
        var top = card.window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        top?.present(alert, animated: true)
    }

    // MARK: They ask you things

    private func ask(_ question: Asked, _ m: Teammate, _ text: String) {
        if asked != nil { skipped() }                       // you never got to the one before
        asked = question; askedText = "\(m.name) asked: \"\(text)\""
        session.questions += 1
        spokenTo = m
        say(m, text)
    }

    private func skipped() { note(.app, askedText + " You didn't answer.") ; asked = nil }

    /// When it's been quiet for a while, someone speaks up. Each thing only once, and always about what's really going on
    private func speakUp() {
        guard asked == nil, thinking == nil, !box.isBusy, !Narrator.shared.isTalking, crew.allSatisfy(\.steps.isEmpty) else { return }
        // Something new was measured and you have a plan: someone says what it means for the plan. Then it's up to you
        if let link = MacLink.saved, clock >= noAIUntil, !plan.isEmpty, readings > toldQuietly, clock - lastSpoke > 3 {
            toldQuietly = readings
            think(link, "") {}
            return
        }
        guard clock - lastSpoke > 25 else { return }
        func once(_ key: String) -> Bool { alreadyAsked.insert(key).inserted }
        let top = known.max { $0.rate < $1.rate }, things = places.filter { !["Door", "Container"].contains($0.kind) }
        func closest(_ p: SIMD2<Float>) -> CrewPlace? { things.min { simd_distance($0.spot, p) < simd_distance($1.spot, p) } }
        if let top, top.rate > 200, let by = closest(top.at) {
            if !leona.isGone, once("means") { ask(.open(leona), leona, "Enrico read \(sv(top.rate)) by \(by.said). What does that tell you?"); return }
            if !richard.isGone, !richard.overLimit, simd_distance(containerSpot, top.at) > 3, once("closer") {
                ask(.sure(richard, [.bring(by.name)]), richard, "Want me to push the container over to \(by.said)? Then it's a shorter carry."); return
            }
        }
        if let worst = crew.filter({ !$0.isOut && $0.dose > mission.limit / 2 }).first, once("half " + worst.name) {
            let asks = worst === leona ? richard : leona
            if !asks.isGone { ask(.open(asks, byOrder: true), asks, "\(worst.name) has taken \(sv(worst.dose)) of \(DoseWords.whole(mission.limit)). How much longer do you need them in there?"); return }
        }
        if !leona.isGone, once("next") { ask(.open(leona, byOrder: true), leona, "What are we waiting for?") }
    }

    /// "What do you think?" Each in their own way, from what the team really knows
    private func opinion(_ m: Teammate) -> String {
        let things = places.filter { !["Door", "Container"].contains($0.kind) }, top = known.max { $0.rate < $1.rate }
        let by = top.flatMap { t in things.min { simd_distance($0.spot, t.at) < simd_distance($1.spot, t.at) } }
        switch m.role {
        case .surveyor:
            guard let top, let by else { return "I haven't measured anything yet. Send me somewhere." }
            return "The highest I've read is \(sv(top.rate)) an hour, by \(by.said). That's all I know."
        case .extractor:
            let near = top?.at ?? door
            guard let open = things.filter({ t in standing(by: t.spot) != nil && !known.contains { simd_distance($0.at, t.spot) < 1.5 } }).min(by: { simd_distance($0.spot, near) < simd_distance($1.spot, near) }) else { return "We've measured everywhere. So where was it highest?" }
            return "Nobody has measured by \(open.said) yet. I'd check that before I go in."
        case .hauler: return by.map { "It's \($0.said), for sure. Let's grab it and go." } ?? "Let's just walk in and look."
        }
    }

    private func heard(_ said: String) {
        guard phase == .lead else { return }
        thinking?.cancel(); thinking = nil                  // what you say now replaces it
        if let s = surprisedAt { session.moments[s.moment].what += ". You answered after \(Int(clock - s.t)) s"; surprisedAt = nil }
        let talkSoFar = session.lines.suffix(4).map { "\($0.who == "You" ? "Leader" : $0.who): \($0.text)" }
        let words = CrewWords.fixNumbers(said, places: places)
        Narrator.shared.stop()                              // you talk, they listen
        jot("YOU SAID", "(\(box.wasTalked ? "talked" : "typed")) \(said)" + (words == said ? "" : "  ->  \(words)"))
        add("You", words)
        box.clear()

        let question = asked
        asked = nil
        // The AI hears everything, with all the team knows. Only stop, get out, and a plain yes or no to them don't need it: those have to be quick
        if let link = MacLink.saved, clock >= noAIUntil, !isWayOut(words), !isQuick(words, to: question) {
            think(link, words) { [weak self] in
                guard let self, self.phase == .lead else { return }
                self.plainly(said, words, question: self.asked == nil ? question : nil, talkSoFar)
            }
        } else { plainly(said, words, question: question, talkSoFar) }
    }

    // MARK: The AI thinks and talks for them

    private func isQuick(_ words: String, to question: Asked?) -> Bool {
        guard words.split(separator: " ").count <= 4 else { return false }
        switch question {
        case .sure, .shortcut: return CrewWords.isYes(words) || CrewWords.isNo(words)
        case .which: return CrewWords.number(in: words) != nil
        default: return false
        }
    }

    private func teamKnows() -> [String] {
        func doing(_ m: Teammate) -> String {
            if m.isGone { return "went home, can't help anymore" }
            var what = m.steps.isEmpty ? "waiting, finished with every earlier order" : m.steps.contains { if case .walk = $0 { return true }; return false } ? "on the way to \(m.place.map(said) ?? "the place they were sent")" : "busy"
            let measures = m.steps.flatMap { step -> [String] in if case .measure(let names) = step { return names }; return [] }
            if !measures.isEmpty {
                what = "busy, still to measure in this order: \(measures.joined(separator: ", "))"
            } else if !m.steps.isEmpty {
                let queue: [String] = m.steps.compactMap { step in
                    switch step {
                    case .take(let p): return "get source from \(said(p))"
                    case .putDown: return "put source in container"
                    case .grabCart: return "grab container"
                    case .leaveCart: return "leave container at \(m.place.map(said) ?? "destination")"
                    case .out: return "head out"
                    default: return nil
                    }
                }
                if !queue.isEmpty { what = "busy, still to do: \(queue.joined(separator: ", then "))" }
            }
            if m.isCarrying { what += ", carrying the source in the tongs" }
            if m.isPushing { what += ", pushing the container" }
            if m.overLimit { what += ", over the limit and has to stay out" }
            return what
        }
        let beside = places.filter { $0.kind != "Container" }.min { simd_distance($0.spot, containerSpot) < simd_distance($1.spot, containerSpot) }
        let state = TeamFacts.RoundState(
            team: crew.map { .init(name: $0.name, at: $0.at, doing: doing($0), dose: $0.dose, isOut: $0.isOut) },
            places: places,
            readings: known, stops: stops, empty: empty, noWay: noWay, path: path,
            containerNear: beside?.said ?? "the door", containerShut: hidden.isShut,
            meterDead: session.meterDied != nil, spokenTo: spokenTo.name,
            habits: memory.habits, recentRounds: memory.recentRounds, limit: mission.limit
        )
        return TeamFacts.lines(blueprint: blueprint, state: state)
    }

    /// `without` = no AI could answer: go on with plain words. `words` empty = you're quiet, and someone speaks up
    private func think(_ link: MacLink, _ words: String, without: @escaping () -> Void) {
        let talk = session.lines.dropLast(words.isEmpty ? 0 : 1).suffix(16).map { "\($0.who == "You" ? "Leader" : $0.who): \($0.text)" }
        let job = TeamTalk(said: words, goal: mission.goal == .find ? "find where the hidden source is" : mission.goal == .bringOut ? "find the hidden source and get it into the container" : "practice working together",
                           limit: DoseWords.whole(mission.limit), plan: plan, talk: talk, places: places.map(\.name), facts: teamKnows(), mustCall: mission.goal == .find)
        if !words.isEmpty { box.think("…") }
        let start = CACurrentMediaTime()
        thinking = Task { [weak self] in
            var reply: TeamReply?, problem = ""
            do { reply = try await link.talk(job) } catch { problem = "\(error)" }
            guard let self, !Task.isCancelled, self.phase == .lead else { return }
            self.thinking = nil
            if words.isEmpty { if self.box.isBusy { return } } else { self.box.clear() }       // you started talking: they listen
            guard let reply else {
                self.jot("AI", "no answer (\(problem)). Plain words for a minute")
                self.noAIUntil = self.clock + 60
                without(); return
            }
            self.jot("AI", String(format: "%.1f s, ", CACurrentMediaTime() - start) + "\(reply.by ?? "?"). Orders: " + (reply.orders.isEmpty ? "none" : reply.orders.map { "\($0.who) \($0.do) \($0.place ?? "")" }.joined(separator: ", ")) + ". Plan: \(reply.plan)")
            if !reply.plan.isEmpty { self.plan = reply.plan }
            if let note = reply.remember, !note.isEmpty { self.memory.remember(note); self.memory.save(to: TeamMemory.file(for: self.folder)) }
            self.carryOut(reply, words)
        }
    }

    private func carryOut(_ reply: TeamReply, _ words: String) {
        var lines: [(who: Teammate, text: String)] = reply.say.compactMap { s in crew.first { $0.name == s.who }.map { ($0, s.text) } }
        var each: [(who: Teammate, orders: [CrewOrder])] = []
        for o in shortestWalk(reply.orders) {
            // Enrico has the meter: wherever you send him, you want to know what it reads
            let what = o.do == "go" && o.who == enrico.name && !["Door", "Container"].contains(o.place) ? "measure" : o.do
            guard let who = crew.first(where: { $0.name == o.who }), let orders = CrewWords.orders([(what, o.place)], places: places) else { continue }
            if let k = each.firstIndex(where: { $0.who === who }) { each[k].orders += orders } else { each.append((who, orders)) }
        }
        if !words.isEmpty {
            session.orders += each.isEmpty ? 0 : 1
            if CrewWords.split(words, crew: crew.map(\.name)).first?.who.isEmpty == false { session.named += 1 }
        }
        for e in each {
            // You already said why: Leona doesn't ask again
            for case .take(let place?) in e.orders where ["because", "since", "highest", "hottest", "reading", "most"].contains(where: { words.lowercased().contains($0) }) && explained.insert(place).inserted { reasons.append((place, words)) }
            let mine = lines.filter { $0.who === e.who }.map(\.text).joined(separator: " ")
            lines.removeAll { $0.who === e.who }
            spokenTo = e.who
            take(e.who, e.orders, line: mine.isEmpty ? nil : mine)
        }
        for l in lines where !l.who.isGone { spokenTo = l.who; say(l.who, l.text) }
    }

    /// "Everything over there": the AI says which places, our code which one first, because only it knows the gaps nobody fits through.
    /// Places you named yourself stay in your order
    private func shortestWalk(_ orders: [TeamReply.Order]) -> [TeamReply.Order] {
        var left = orders[...], sorted: [TeamReply.Order] = [], at = Dictionary(uniqueKeysWithValues: crew.map { ($0.name, $0.at) })
        while let first = left.first {
            let same = first.group == nil ? left.prefix(1) : left.prefix { $0.group == first.group && $0.who == first.who }
            left = left.dropFirst(same.count)
            let spots = same.compactMap { o in places.first { $0.name == o.place }?.spot }
            guard let from = at[first.who], spots.count == same.count else { sorted += same; continue }
            let trip = ground.round(spots, from: from), stops = Array(same)
            sorted += trip.order.map { stops[$0] }; at[first.who] = trip.end
        }
        return sorted
    }

    // MARK: Without AI: plain words

    private func plainly(_ said: String, _ words: String, question: Asked?, _ talkSoFar: [String]) {
        var words = words
        let first = CrewWords.split(words, crew: crew.map(\.name)).first
        let isOrder = isWayOut(words) || CrewWords.hasOrder(words, crew: crew.map(\.name))
        switch question {
        case .which(let kind, let order): if let n = CrewWords.number(in: words) { session.answered += 1; words = order.replacingOccurrences(of: "%", with: "\(kind) \(n)") }
        case .sure(let who, let orders):
            if CrewWords.isYes(words) { session.answered += 1; take(who, orders, sure: true); return }
            if CrewWords.isNo(words), !isOrder { session.answered += 1; say(who, who === richard ? "Fine. I'll wait." : "Okay. I'm staying put."); return }
        case .shortcut(let who, let end):
            if CrewWords.isNo(words) || words.lowercased().contains("path") { session.answered += 1; take(who, [.follow], sure: true); return }
            if CrewWords.isYes(words) { session.answered += 1; cutAcross(who, to: end); return }
        case .open(let who, let byOrder):
            // An order or a question inside your answer still counts: never just "Okay, that helps"
            let wantsMore = isOrder || CrewWords.asksPolitely(words) || CrewWords.isQuestion(words)
            if byOrder, wantsMore { session.answered += 1 }
            if !wantsMore { session.answered += 1; say(who, who === richard ? "Sure. Let's go then." : "Okay, that helps."); return }
        case .why(let who, let place, let isAnswer):
            if !isOrder {
                session.answered += 1
                reasons.append((place, said)); explained.insert(place)
                if isAnswer { finish(found: isRight(place), "You said it's in \(self.said(place)).") } else if who.role == .extractor, mission.goal != .find { take(who, [.take(place)], sure: true) } else { say(who, "Okay. Send Leona in when you're ready.") }
                return
            }
        case nil: break
        }
        switch question { case nil, .which, .open(_, byOrder: true): break; default: skipped() }
        session.orders += 1
        if first?.who.isEmpty == false { session.named += 1 }

        let parts = CrewWords.split(words, crew: crew.map(\.name))
        if CrewWords.isKeepGoing(words) {
            for who in team(parts.first?.who ?? []) {
                if !who.steps.isEmpty { say(who, "Copy, still going.") } else if let place = who.place { take(who, [.go(place)]) } else { say(who, "Going where?") }
            }
            return
        }
        let plain = parts.map { part in (who: team(part.who), words: part.words, understood: CrewWords.understand(part.words, places: places, last: lastPlace)) }
        // "Stop!" without a name is for everyone who's doing something
        if parts.count == 1, parts[0].who.isEmpty, isWayOut(words) {
            let moving = crew.filter { !$0.isGone && (!$0.steps.isEmpty || !$0.isOut && simd_distance($0.at, door) > 1.5) }
            act(moving.isEmpty ? [spokenTo] : moving, plain[0].understood, words); return
        }
        let clear = !CrewWords.isTricky(words) && plain.allSatisfy { p in
            if p.words.isEmpty { return true }
            switch p.understood { case .nothing, .noPlace, .noSuchPlace: return false; default: return true }
        }
        guard !clear, let link = MacLink.saved else { for p in plain { act(p.who, p.understood, p.words) }; return }
        box.think("Working out what you mean…")
        let listener = plain.first?.who.first ?? spokenTo
        thinking = Task { [weak self, places] in
            let reply = try? await link.order(said: words, talk: talkSoFar, places: places.map(\.name))
            guard let self, !Task.isCancelled, self.phase == .lead else { return }
            self.thinking = nil
            self.box.clear()
            self.jot("MAC AI", reply.map { "\($0.orders.map { "\($0.who): \($0.do) \($0.place ?? "")" }.joined(separator: ", ")) \($0.unclear ?? "")" } ?? "no answer")
            // Everyone's own orders, in the order they were said
            var each: [(who: Teammate, orders: [CrewOrder])] = [], isReadable = reply?.orders.isEmpty == false
            for o in reply?.orders ?? [] {
                guard let orders = CrewWords.orders([(o.do, o.place)], places: places) else { isReadable = false; break }
                let who = o.who == "everyone" ? self.crew : self.crew.filter { $0.name == o.who }
                for m in who.isEmpty ? [listener] : who { if let k = each.firstIndex(where: { $0.who === m }) { each[k].orders += orders } else { each.append((m, orders)) } }
            }
            if isReadable { for e in each { self.spokenTo = e.who; self.take(e.who, e.orders) } }
            else if let question = reply?.unclear, !question.isEmpty { self.unclear(said); self.say(listener, question) }
            else if CrewWords.isTricky(words) { self.unclear(said); self.say(listener, "I'm not sure what you want. Say it once more, short.") }       // better than acting on half of it
            else { for p in plain { self.act(p.who, p.understood, p.words) } }                                                         // no Mac, or it didn't know either
        }
    }

    private func unclear(_ said: String) { session.unclear += 1; note(.app, "They didn't understand: \"\(said)\"") }

    private func isWayOut(_ words: String) -> Bool {
        guard words.split(separator: " ").count <= 5, case .orders(let o) = CrewWords.understand(words, places: places, last: nil) else { return false }
        return o == [.stop] || o == [.leave]
    }

    /// Nobody named = whoever you talked to last
    private func team(_ names: [String]) -> [Teammate] { names.isEmpty ? [spokenTo] : crew.filter { names.contains($0.name) } }

    private func act(_ who: [Teammate], _ understood: CrewUnderstood, _ words: String) {
        guard phase == .lead, let first = who.first else { return }
        spokenTo = first
        if words.isEmpty { say(first, "Yes?"); return }
        switch understood {
        case .which(let kind):
            let names = who.map(\.name).joined(separator: " and "), lower = words.lowercased()
            let order = lower.contains("source") ? "\(names) get the source from %" : lower.contains("it's") || lower.contains("it is") ? "it's in %" : "\(names) go to %" + (CrewWords.wantsReading(words) ? " and measure it" : "")
            unclear(words)
            ask(.which(kind, order), first, "Which \(kind.lowercased())? I see \(places.filter { $0.kind == kind }.count). Give me the number on the sign.")
        case .nothing: unclear(words); say(first, "Say again?")
        case .noPlace: unclear(words); say(first, "Where to?")
        case .noSuchPlace(let what): unclear(words); say(first, "I don't see a \(what) in here. Where do you mean?")
        case .orders(let orders): for m in who { take(m, orders) }
        }
    }

    /// They say the whole order back first. A new order replaces the old one. `sure` = you already answered their question
    /// `line` = the AI's own words for it. Only said if they can really do it
    private func take(_ m: Teammate, _ orders: [CrewOrder], sure: Bool = false, line: String? = nil) {
        guard phase == .lead else { return }
        jot("UNDERSTOOD", "\(m.name) at \(spot(m.at)): " + orders.map { "\($0)" }.joined(separator: ", "))
        if m.isGone { say(m, "I'm out for today. You'll have to do it without me."); return }
        let answers = orders.compactMap { $0 == .report ? report(m) : $0 == .ideas ? opinion(m) : nil }
        if answers.count == orders.count { say(m, answers.joined(separator: " ")); return }         // they keep walking while they answer
        if m.overLimit, orders != [.report] { say(m, "I'm over my limit. I have to stay out."); return }
        var back: [String] = [], from = m.at, todo: [Teammate.Step] = [], ways: [SIMD2<Float>] = [], around: String?
        /// false = they can't get there, and say so
        func walk(to name: String, reaching: Bool = false) -> Bool {
            guard let place = places.first(where: { $0.name == name }), let way = way(from: from, to: place.spot, reaching: reaching) else {
                jot("NO WAY", "\(m.name) to \(name)"); if !noWay.contains(name) { noWay.append(name) }; say(m, "I can't get to \(said(name)) from here. There isn't enough space to walk up to it."); return false
            }
            let detour = ground.detour(of: way)
            jot("ROUTE", "\(m.name) to \(name): " + routeText(way, detour))
            if around == nil, let detour { around = whyAround(detour, to: name) }
            m.place = name; lastPlace = name
            guard way.count > 1 else { return true }
            from = way[way.count - 1]; ways += way
            todo.append(.walk(way, said(name)))
            return true
        }
        loop: for order in orders {
            // Carrying the source, "to the door" and "to the container" both mean: put it in
            let order = m.isCarrying && (order == .go("Container") || order == .go("Door")) ? CrewOrder.leave : order
            switch order {
            case .stop: back.append(todo.isEmpty ? (m.isCarrying ? "holding here, with the source" : "holding here") : "waiting there")
            case .report: todo.append(.say(report(m)))
            case .ideas: todo.append(.say(opinion(m)))
            case .leave:
                guard walk(to: m.isCarrying ? "Container" : "Door") else { return }
                back.append(m.isCarrying ? "bringing it to the container" : "getting out"); todo.append(m.isCarrying ? .putDown : .out)
            case .go(let name):
                guard walk(to: name) else { return }
                back.append("going to \(said(name))")
            case .follow:
                guard let end = path.last else { say(m, "I don't see a path. Tap the floor to draw one."); return }
                if m === richard, !sure, let straight = way(from: m.at, to: end) {
                    let saved = length(along: path, from: m.at) - long(straight)
                    if saved >= 1 { ask(.shortcut(m, end), m, "I could cut straight across and save \(Int(saved.rounded())) m. Okay?"); return }
                }
                for p in path {
                    guard let way = way(from: from, to: p) else { say(m, "I can't get along that path."); return }
                    if way.count > 1 { from = way[way.count - 1]; ways += way; todo.append(.walk(way, "")) }
                }
                jot("ROUTE", "\(m.name) along the path you drew: " + routeText(ways, nil))
                m.place = nil
                back.append("following your path"); todo.append(.say("I'm at the end of your path."))
            case .measure(let name):
                guard m.role == .surveyor else { say(m, "I don't have a meter. Enrico does."); return }
                if let name {
                    // Already standing by this one too: one reading counts for both, instead of saying the same number twice
                    if case .measure(let names)? = todo.last, !names.isEmpty, let spot = places.first(where: { $0.name == name })?.spot, let on = way(from: from, to: spot), long(on) < Self.sameSpot {
                        if !names.contains(name) { todo[todo.count - 1] = .measure(names + [name]); back.append("checking \(said(name))") }
                        continue
                    }
                    guard walk(to: name) else { if orders.count > 1 { continue }; return }         // one he can't reach doesn't cancel the rest
                    if back.last == "going to \(said(name))" { back.removeLast() }       // "go to the sink and measure it" is one thing
                    back.append("going to \(said(name)) to take a reading")
                } else { back.append("measuring here") }
                todo.append(.measure(name.map { [$0] } ?? []))
            case .call(let name):
                if mission.goal != .bringOut { why(m, name, isAnswer: mission.goal == .find) } else { lastPlace = name; say(m, "Copy, \(said(name)). Tell Leona to get it when you're sure.") }
                return
            case .bring(let name):
                guard m.role == .hauler else { say(m, "That's Richard's job."); return }
                if !m.isPushing {
                    guard walk(to: "Container") else { return }
                    todo.append(.grabCart)
                }
                guard walk(to: name) else { return }
                back.append("pushing the container to \(said(name))"); todo.append(.leaveCart)
            case .take(let name):
                guard mission.goal != .find else { say(m, "We only have to find it today. Where do you think it is?"); return }
                guard m.role == .extractor else { say(m, "I can't pick it up. Leona has the tongs."); return }
                if m.isCarrying { say(m, "I already have it."); return }
                guard let name = name ?? lastPlace, name != "Door" else { say(m, "Get it from where?"); return }
                if hidden.isShut { say(m, "It's already in the container."); return }
                guard explained.contains(name) else { why(m, name, isAnswer: false); return }
                guard walk(to: name, reaching: true) else { return }
                back.append("going to \(said(name)) to get the source"); todo.append(.take(name))
                break loop                                                                  // bringing it to the container is part of it
            }
        }
        if m.role == .extractor, !sure, !m.isCarrying, let worst = highest(along: ways), worst > Self.questionable {
            ask(.sure(m, orders), m, "Enrico read \(sv(worst)) an hour on that way. Go anyway?"); return
        }
        if m.role == .extractor, !sure, !m.isCarrying, let end = ways.last, simd_distance(end, m.at) > 2, !known.contains(where: { simd_distance($0.at, end) < 2 }), alreadyAsked.insert("unmeasured").inserted {
            ask(.sure(m, orders), m, "Nobody has measured over there yet. Go anyway?"); return
        }
        letGo(m); m.clear(); m.isOut = false
        if !back.isEmpty {
            let all = back.joined(separator: ", then ")
            // Going around: they say why, so it doesn't look like a mistake. Not while getting out, that has to be quick
            say(m, (line ?? all.prefix(1).uppercased() + all.dropFirst() + ".") + (orders.first == .leave ? "" : around.map { " " + $0 } ?? ""))
            // Time to catch a mistake before they move. Stop and get out don't wait
            if orders.first != .stop, orders.first != .leave { m.busyUntil = CACurrentMediaTime() + 1.5 }
        }
        m.steps = todo; m.warned = hidden.rate(at: m.at) > DoseWords.high
    }

    /// Before anyone acts on your answer, they want to know how you got there. Your trainer sees it at the end
    private func why(_ m: Teammate, _ place: String, isAnswer: Bool) {
        lastPlace = place
        ask(.why(m, place, isAnswer: isAnswer), m, "Copy, \(said(place)). Why there?")
    }

    private func long(_ way: [SIMD2<Float>]) -> Float { CrewFloor.long(way) }

    /// What a thing is called, from its middle. nil = it has no sign
    private func called(_ middle: SIMD2<Float>) -> CrewPlace? {
        places.filter { !["Door", "Container"].contains($0.kind) && simd_distance($0.spot, middle) < 0.3 }.min { simd_distance($0.spot, middle) < simd_distance($1.spot, middle) }
    }

    private func whyAround(_ d: CrewFloor.Detour, to goal: String) -> String {
        switch d.blocker {
        case .wall: return "There's a wall in between, so I'm going around."
        case .tight(let p): return "The gap by \(called(p)?.said ?? "the equipment") is too tight, so I'm going around."
        case .thing(let p):
            let thing = called(p)
            return thing?.name == goal ? "I have to go around to get to the side I can reach." : "\((thing?.said ?? "some equipment").prefix(1).uppercased() + (thing?.said ?? "some equipment").dropFirst()) is in the way, so I'm going around."
        }
    }

    // MARK: The diary (PlayLog.swift)

    private func jot(_ what: String, _ text: String) { diary?.add(clock, what, text) }

    private func spot(_ p: SIMD2<Float>) -> String { String(format: "(%.1f, %.1f)", p.x, p.y) }

    private func routeText(_ way: [SIMD2<Float>], _ d: CrewFloor.Detour?) -> String {
        guard let a = way.first, let b = way.last else { return "nothing to walk" }
        let why: String
        switch d?.blocker {
        case nil: why = "direct"
        case .wall?: why = "goes around a wall"
        case .tight(let p)?: why = "gap too tight by \(called(p)?.name ?? "something without a sign")"
        case .thing(let p)?: why = "goes around \(called(p)?.name ?? "something without a sign")"
        }
        let turns = stride(from: 0, to: way.count, by: 10).map { spot(way[$0]) }.joined(separator: " ")
        return String(format: "walks %.1f m, straight line %.1f m, ", long(way), simd_distance(a, b)) + why + ". Stops at \(spot(b)). Way: \(turns)"
    }

    private func length(along path: [SIMD2<Float>], from: SIMD2<Float>) -> Float {
        zip([from] + path, path).reduce(0) { $0 + (way(from: $1.0, to: $1.1).map(long) ?? 0) }
    }

    /// Richard's way: straight to the end of your path
    private func cutAcross(_ m: Teammate, to end: SIMD2<Float>) {
        guard let way = way(from: m.at, to: end) else { return }
        letGo(m); m.clear(); m.isOut = false; m.place = nil
        say(m, "Cutting across.")
        m.steps = [.walk(way, ""), .say("Told you. I'm there.")]; m.busyUntil = CACurrentMediaTime() + 1
    }

    /// Leaves the container where it is now
    private func letGo(_ m: Teammate) { m.isPushing = false }

    private func highest(along way: [SIMD2<Float>]) -> Double? {
        known.filter { k in way.contains { simd_distance($0, k.at) < 0.5 } }.map(\.rate).max()
    }

    private func isRight(_ name: String) -> Bool {
        guard let mine = places.first(where: { $0.name == name })?.spot, let real = places.first(where: { $0.name == answer })?.spot else { return false }
        return simd_distance(mine, real) <= Self.near
    }

    private func report(_ m: Teammate) -> String {
        let by = places.min { simd_distance($0.spot, m.at) < simd_distance($1.spot, m.at) }?.said ?? "the door", rate = hidden.rate(at: m.at)
        return "I'm by \(by). " + (m.role != .surveyor ? "" : session.meterDied != nil ? "My meter is dead. " : "The meter reads \(perHour(rate)), that's \(DoseWords.level(rate)). ") + "My dose so far is \(sv(m.dose))."
    }

    private func said(_ name: String) -> String { places.first { $0.name == name }?.said ?? name.lowercased() }

    private func say(_ who: Teammate, _ text: String) { add(who.name, text) }

    private func add(_ who: String, _ text: String) {
        session.lines.append(.init(t: clock, who: who, text: text)); lastSpoke = clock
        if who != "You" { jot(who, text); sayAloud(as: who, text) }
        talk.add(session.lines[session.lines.count - 1])
        if who != "You" { UIAccessibility.post(notification: .announcement, argument: text) }
    }

    /// Out loud, in their own voice. They take turns: nobody talks over anybody
    private func sayAloud(as who: String, _ text: String) {
        guard !muted else { return }
        if !hasVoice { turnOnVoice() }
        Narrator.shared.add(RundownStep(text: text, target: .none).spoken, as: Narrator.Cast(rawValue: who.lowercased()) ?? .poppy)
    }

    private func sv(_ v: Double) -> String { "\(v < 10 ? String(format: "%.1f", v) : DoseWords.whole(v)) µSv" }

    /// What the meter reads. Without the unit, so it can't be mixed up with a dose: only a dose is said in microsieverts
    private func perHour(_ rate: Double) -> String { "\(rate < 10 ? String(format: "%.1f", rate) : DoseWords.whole(rate)) an hour" }

    private var statusHeldUntil = 0.0

    private func showStatus() {
        guard CACurrentMediaTime() > statusHeldUntil else { return }
        if status.text?.isEmpty == false { status.text = "" }
        let isEmpty = clearPath.isHidden
        if pathRow.isHidden != isEmpty { pathRow.isHidden = isEmpty }
    }

    private func showPanel() {
        switch phase {
        case .setup, .done: panel.isHidden = true
        case .briefing where demoReading: panel.show(meter: hidden.rate(at: enrico.at))
        case .briefing, .lead, .review:
            let time = phase == .review ? replay : clock, isDead = session.meterDied.map { $0 <= time } ?? false
            panel.show(crew.map { m in
                let hasMeter = m.role == .surveyor && phase != .briefing && !m.isOut, rate = hidden.rate(at: m.at)
                return .init(name: m.name, doing: doing(m), dose: m.dose, meter: !hasMeter ? nil : isDead ? "dead" : "\(DoseWords.whole(rate)) µSv/h, \(DoseWords.level(rate))",
                             meterStatus: hasMeter && !isDead ? TeamStatus.meter(rate) : .fine)
            }, limit: phase == .briefing ? mission.limit : session.limit, isTight: isTyping)
        }
    }

    private var isTyping: Bool {
        guard let screen = card.superview else { return false }
        return screen.bounds.height - screen.keyboardLayoutGuide.layoutFrame.minY > 120       // without a keyboard that's only the bottom edge
    }

    private func doing(_ m: Teammate) -> String {
        if m.isOut { return "out" }
        if m.isCarrying { return "carrying" }
        if m.reaching != nil { return "reaching" }
        if phase == .review { return m.isPushing ? "pushing" : "" }          // the recording doesn't keep their orders
        if m.isGone || m.overLimit { return "heading out" }
        if m.isPushing { return "pushing" }
        switch m.steps.first {
        case .walk?: return "walking"
        case .measure?: return "measuring"
        default: return "waiting"
        }
    }

    // MARK: The path you draw

    func tapped(_ spot: SIMD2<Float>?) {
        guard phase == .lead, let spot, let cell = standing(by: spot) else { return }
        path.append(heat.cellCenter(col: cell.col, row: cell.row))
        jot("TAPPED", "the floor at \(self.spot(path[path.count - 1]))")
        drawPath()
    }

    private func drawPath() {
        pathLayer.children.removeAll()
        clearPath.isHidden = path.isEmpty
        let color = EquipmentModels.color(0.25, 0.60, 1)
        for (k, p) in path.enumerated() {
            let dot = EquipmentModels.cylinderZ(radius: 0.13, length: 0.03, at: [p.x, 0.05, p.y], color)
            dot.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0]) * dot.orientation
            pathLayer.addChild(dot)
            guard k > 0, let way = way(from: path[k - 1], to: p) else { continue }
            for (a, b) in zip(way, way.dropFirst()) where simd_distance(a, b) > 0.01 { pathLayer.addChild(EquipmentModels.bar([a.x, 0.045, a.y], [b.x, 0.045, b.y], thick: [0.02, 0.09], color)) }
        }
    }

    // MARK: Moving

    private func way(from: SIMD2<Float>, to spot: SIMD2<Float>, reaching: Bool = false) -> [SIMD2<Float>]? {
        guard let end = (reaching ? ground.tongsAway(from: spot, reach: Self.tongs, walkingFrom: from) : nil) ?? ground.standing(by: spot, from: from) else { return nil }
        return ground.way(from: from, to: end)
    }

    private func standing(by spot: SIMD2<Float>) -> (col: Int, row: Int)? { ground.standing(by: spot) }

    /// The dose Leona takes if everything goes right: straight in, pick it up, straight out. Counted the same way as in move()
    private func leastDose(_ place: CrewPlace) -> Double {
        let source = HiddenSource(at: [place.spot.x, 0.8, place.spot.y], room: room)
        guard let way = way(from: leonaSpot, to: place.spot, reaching: true), let end = way.last, let back = self.way(from: end, to: door) else { return .infinity }
        func perSecond(_ rate: Double) -> Double { rate / 3600 * 10 }
        var dose = perSecond(source.rate(at: end)) * Self.pickUp
        for (a, b) in zip(way, way.dropFirst()) { dose += perSecond(source.rate(at: b)) * Double(simd_distance(a, b) / Teammate.speed) }
        let held = HiddenSource.rateAt1m / Double(Self.tongs * Self.tongs)
        for (a, b) in zip(back, back.dropFirst()) { dose += perSecond(held) * Double(simd_distance(a, b) / Teammate.speed) }
        return dose
    }

    /// The signs face you and stay readable from far away
    private func turnSigns(_ eye: SIMD3<Float>) {
        for sign in signs.children {
            let to = eye - sign.position(relativeTo: nil)
            guard simd_length(SIMD2(to.x, to.z)) > 1e-5 else { continue }
            sign.setOrientation(simd_quatf(angle: atan2(to.x, to.z), axis: [0, 1, 0]), relativeTo: nil)
            sign.scale = SIMD3(repeating: min(max(simd_distance(stageRoot.convert(position: eye, from: nil), sign.position) * 0.08, 0.35), 1.5))
        }
    }

    func tick(eye: SIMD3<Float>) {
        defer { showPanel() }
        let now = CACurrentMediaTime(), dt = min(now - lastTick, 0.1), you = stageRoot.convert(position: eye, from: nil)
        lastTick = now
        turnSigns(eye)
        switch phase {
        case .setup, .done: for m in crew { m.stand(you) }
        case .review: play(dt, you)
        case .briefing:
            let wave = waveFrom.map { Float(min(max((now - $0) / 1.6, 0), 1)) } ?? 0
            func hand(_ m: Teammate) -> Float { let w = waves[m.name].map { Float((now - $0) / 1.6) } ?? wave; return w < 1 ? w : 0 }
            for m in [leona, richard] { m.stand(you, wave: hand(m)) }
            if case .walk(let way, _)? = enrico.steps.first { if enrico.walk(way, dt * 0.6) { enrico.steps = [] } } else if demoReading { enrico.pose(moving: false) } else { enrico.stand(you, wave: hand(enrico)) }
        case .lead:
            clock += dt
            if Narrator.shared.isTalking || box.isBusy { lastSpoke = clock }
            for m in crew where phase == .lead { move(m, now, dt, you) }
            guard phase == .lead else { return }
            if clock - (session.frames.last?.t ?? -1) >= LeadSession.every { session.frames.append(frameNow) }
            showStatus(); speakUp()
        }
    }

    private func move(_ m: Teammate, _ now: Double, _ dt: Double, _ you: SIMD3<Float>) {
        // Keep multi-stop readings and walks in step with the voice, unless someone is leaving or carrying the source
        let isLeaving = m.overLimit || m.isGone || m.steps.contains { if case .out = $0 { return true }; return false }
        let holdingForVoice: Bool = {
            guard !muted, Narrator.shared.isTalking, !isLeaving, !m.isCarrying, let first = m.steps.first else { return false }
            switch first {
            case .measure, .walk: return m.busyUntil > 0 && now < m.busyUntil + 12      // never forever: a phone call can cut the voice off
            default: return false
            }
        }()
        let here = hidden.rate(at: m.at), isWaiting = (now < m.busyUntil || holdingForVoice) && m.reaching == nil
        let isWorking = !isWaiting && !m.steps.isEmpty || m.reaching != nil && !m.isCarrying
        // Work counts ten times faster than real time, so what you choose shows. While they wait for you, it's real time: thinking is fine
        if !m.isOut { m.dose += here * dt / 3600 * (isWorking ? 10 : 1) }
        if m.dose > mission.limit, !m.overLimit {
            m.overLimit = true
            note(.app, "\(m.name) went over the limit")
            if m.isCarrying { say(m, "I'm over my limit. Bringing it straight in.") }
            else {
                say(m, "I'm at my limit. I'm heading out.")
                letGo(m); m.clear(); m.reaching = nil
                if let way = way(from: m.at, to: door), way.count > 1 { m.steps = [.walk(way, ""), .out] } else { m.steps = [.out] }
            }
        }
        guard now >= m.busyUntil, !holdingForVoice, let step = m.steps.first else { m.stand(you); return }
        switch step {
        case .say(let text): m.steps.removeFirst(); say(m, text)
        case .measure(let names):
            m.steps.removeFirst()
            readings += 1
            m.busyUntil = now + 1.2
            guard session.meterDied == nil else { say(m, "I can't. My meter is dead."); return }
            session.readings.append(.init(t: clock, at: m.at, rate: here))
            let isSame = stops.last.map { simd_distance($0.at, m.at) < Self.sameSpot && abs($0.rate - here) <= here * 0.05 } ?? false
            stops.append(.init(names: names.isEmpty && isSame ? stops.last?.names ?? [] : names, at: m.at, rate: here))     // still beside the same thing
            let whereText = names.isEmpty ? "Here" : "At \(ListFormatter.localizedString(byJoining: names.map(said)))"
            say(m, isSame ? "\(whereText) I'm in the same spot as before, so it's the same reading: \(perHour(here))." : "\(whereText), the meter reads \(perHour(here)). That's \(DoseWords.level(here)).")
        case .out:
            m.steps.removeFirst(); m.isOut = true
            say(m, "I'm out. I took \(sv(m.dose)).")
            if m.overLimit, m.role == .extractor, mission.goal == .bringOut { finish(found: false, "Leona reached the limit, so nobody can bring it out.") }
        case .take(let name):
            guard let spot = places.first(where: { $0.name == name })?.spot else { m.steps = []; return }
            if m.reaching == nil { m.facing = simd_normalize(spot - m.at + SIMD2(1e-4, 0)); m.reaching = [spot.x, 0.8, spot.y]; m.busyUntil = now + Self.pickUp; m.pose(moving: false); return }
            m.steps = []
            guard isRight(name) else { m.reaching = nil; wrongTries += 1; if !empty.contains(name) { empty.append(name) }; note(.app, "Leona went to \(said(name)), and it wasn't there"); say(m, "Nothing in \(said(name)). It isn't here."); return }
            m.isCarrying = true; ball.isEnabled = true
            say(m, name == answer ? "Got it. Bringing it out." : "It's in \(said(answer)), right next to it. Got it. Bringing it out.")
            if let way = way(from: m.at, to: containerSpot) { m.steps = [.walk(way, ""), .putDown]; m.next = 1 }
            hold(m)
        case .grabCart:
            m.steps.removeFirst(); m.next = 1
            if simd_distance(m.at, containerSpot) > 1.5 { m.steps = []; say(m, "The container isn't here anymore."); return }
            m.isPushing = true
        case .leaveCart:
            m.steps.removeFirst(); letGo(m)
            say(m, "Container's here.")
        case .putDown:
            // Richard may have moved it meanwhile
            if simd_distance(m.at, containerSpot) > 1.6, let way = way(from: m.at, to: containerSpot), way.count > 1 { m.steps = [.walk(way, ""), .putDown]; m.next = 1; return }
            m.steps = []; m.isCarrying = false; m.reaching = nil
            hidden.isShut = true; ball.isEnabled = false
            say(m, "It's in the container. Lid's on.")
            if mission.goal == .bringOut { finish(found: true, "It's in the container.") }
        case .walk(let way, let to):
            m.busyUntil = 0
            if let end = way.last { marker.isEnabled = true; marker.position = [end.x, 0, end.y] }
            let isThere = m.walk(way, dt)
            if m.isCarrying { hold(m) }
            if m.isPushing { containerSpot = m.at + m.facing * 0.65; box3D.root.position = [containerSpot.x, 0, containerSpot.y] }
            if m.role == .surveyor, session.meterDied == nil {
                dot(here, m.at)
                if here > DoseWords.high, !m.warned { m.warned = true; note(.app, "Enrico walked into high radiation, \(sv(here)) an hour"); say(m, "It's high here, the meter reads \(perHour(here)). Still going, like you said.") }
            }
            if isThere {
                m.steps.removeFirst(); m.next = 1; marker.isEnabled = false
                switch m.steps.first { case nil: if !to.isEmpty { say(m, "I'm at \(to).") }; case .measure: m.busyUntil = now + 1; default: break }
            }
        }
    }

    /// The source hangs at the end of the tongs, as far away as they reach
    private func hold(_ m: Teammate) {
        let end = m.at + m.facing * Self.tongs
        m.reaching = [end.x, 0.95, end.y]; hidden.at = [end.x, 0.95, end.y]; ball.position = hidden.at
        m.pose(moving: true)
    }

    private func dot(_ rate: Double, _ at: SIMD2<Float>) {
        if let lastDot, simd_distance(lastDot, at) < 0.35 { return }
        lastDot = at
        session.readings.append(.init(t: clock, at: at, rate: rate))
        paint(rate, at)
    }

    private func paint(_ rate: Double, _ at: SIMD2<Float>) {
        let c = rate < 10 ? SIMD4(0.30, 0.75, 0.35, 1) : PlanStage.color(rate)
        trail.addChild(EquipmentModels.box([0.2, 0.02, 0.2], at: [at.x, 0.03, at.y], EquipmentModels.color(Double(c.x), Double(c.y), Double(c.z))))
    }

    // MARK: 4. How it went

    private func finish(found: Bool, _ what: String, ended: Bool = false) {
        guard phase == .lead else { return }
        phase = .done
        thinking?.cancel(); thinking = nil; asked = nil
        box.clear(); marker.isEnabled = false
        for m in crew { m.clear(); if !m.isCarrying { m.reaching = nil } }
        session.frames.append(frameNow)
        session.save(for: folder)
        let over = crew.filter { $0.dose > mission.limit }.map(\.name)
        let topDose = crew.max(by: { $0.dose < $1.dose }).map { ($0.name, $0.dose) }
        memory.recordRound(goal: mission.goal.title, found: found, ended: ended, overLimit: over, highestDose: topDose, limit: mission.limit)
        memory.save(to: TeamMemory.file(for: folder))
        jot("END", what + " " + crew.map { "\($0.name) \(sv($0.dose))" }.joined(separator: ", "))
        showRadiation()
        showResult(!found ? ended ? "Round over" : "Not this time" : crew.contains { $0.dose > mission.limit } ? "Found, but over the limit" : "Mission done", what)
    }

    private var frameNow: LeadSession.Frame { .init(t: clock, people: crew.map(\.now), source: hidden.at, isShut: hidden.isShut, container: containerSpot) }

    private func showRadiation() {
        reveal.children.removeAll()
        // Now you see what was there all along
        if let real = places.first(where: { $0.name == answer }) {
            let source = HiddenSource(at: [real.spot.x, 0.8, real.spot.y], room: room)
            let values = heat.inside.indices.map { heat.inside[$0] ? Float(source.rate(at: heat.cellCenter(col: $0 % heat.width, row: $0 / heat.width))) : 0 }
            let map = HeatMapGrid(originX: heat.originX, originZ: heat.originZ, resolution: heat.resolution, width: heat.width, height: heat.height, unit: heat.unit,
                                  values: values, uncertainty: heat.uncertainty, inside: heat.inside)
            reveal.addChild(HeatMapLayer.make(grid: map, floorY: 0))
            ball.position = [real.spot.x, 1.2, real.spot.y]; ball.isEnabled = true
        }
    }

    private func showResult(_ title: String, _ what: String) {
        phase = .done
        var rows = [PlanCard.header(title) { [weak self] in self?.close() },
                    PlanCard.text("\(what) The source was in \(said(answer)). The floor now shows the radiation that was there.", .body),
                    PlanCard.text(crew.map { "\($0.name): \(sv($0.dose))" }.joined(separator: "   ") + "   Limit: \(DoseWords.whole(mission.limit)) each", .subheadline, bold: true),
                    PlanCard.text(facts, .subheadline)]
        if !session.lines.isEmpty { rows += [PlanCard.text("What everyone said", .subheadline, bold: true), talk] }
        rows.append(PlanCard.text("SIMULATED: a made-up source, for practice.", .footnote, color: .lightGray))
        rows.append(PlanCard.button("Look back at \(session.moments.count) moment\(session.moments.count == 1 ? "" : "s")", "play.circle", main: true) { [weak self] in self?.review(0) })
        rows.append(PlanCard.button("Play again") { [weak self] in self?.startLeading() })
        rows.append(PlanCard.button("Change the training") { [weak self] in
            guard let self else { return }
            for layer in [self.trail, self.reveal, self.pathLayer] { layer.children.removeAll() }
            self.ball.isEnabled = false; self.lineUp()
            self.showSetup()
        })
        card.fill(rows)
    }

    /// What the app can count. No score: how clear you were is for the people to say
    private var facts: String {
        func n(_ k: Int, _ one: String) -> String { "\(k) \(one)\(k == 1 ? "" : "s")" }
        return "\(n(session.orders, "order")), \(session.named) with a name. \(n(session.unclear, "order")) they didn't understand. You answered \(session.answered) of \(n(session.questions, "question"))." + (wrongTries > 0 ? " \(n(wrongTries, "wrong place"))." : "")
    }

    // MARK: 5. Look back

    /// One marked moment: it plays again, you say what you were thinking, then the trainer says what they saw
    private func review(_ k: Int) {
        phase = .review
        signs.isEnabled = true; pathLayer.children.removeAll(); marker.isEnabled = false
        for m in crew { m.clear(); m.figure.root.isEnabled = true }
        page = min(max(k, 0), max(session.moments.count - 1, 0))
        slider.minimumValue = 0; slider.maximumValue = Float(max(session.length, 0.1))
        let moment = session.moments.indices.contains(page) ? session.moments[page] : nil
        func again() { replay = max((moment?.t ?? 0) - 6, 0); replayEnd = moment.map { min($0.t + 4, session.length) } ?? session.length }
        again()

        let row = UIStackView(arrangedSubviews: [
            small("Back", "chevron.left") { [weak self] in guard let self else { return }; self.review(self.page - 1) },
            small("Replay", "arrow.counterclockwise") { again() },
            small("Retry here", "arrow.uturn.backward") { [weak self] in guard let self else { return }; self.goOn(from: self.replay) },
            small("Next", "chevron.right") { [weak self] in guard let self else { return }; self.review(self.page + 1) },
        ])
        row.distribution = .fillEqually; row.spacing = 6
        (row.arrangedSubviews[0] as? UIButton)?.isEnabled = page > 0
        (row.arrangedSubviews[3] as? UIButton)?.isEnabled = page + 1 < session.moments.count
        var rows: [UIView] = [PlanCard.header(moment == nil ? "Look back: the whole round" : "Look back: \(page + 1) of \(session.moments.count)") { [weak self] in self?.leaveReview() }]
        if let moment {
            rows += [PlanCard.text("\(LeadSession.clock(moment.t))  \(moment.by)", .subheadline, bold: true, color: moment.kind == .good ? .systemGreen : moment.kind == .talk ? .systemOrange : .lightGray),
                     PlanCard.text(moment.what, .subheadline)]
        } else { rows.append(PlanCard.text("Nothing was marked in this round.", .subheadline)) }
        rows += [replayText, slider]
        if moment != nil {
            rows += [field("You first: what were you thinking?", moment?.thinking ?? "") { [weak self] in guard let self else { return }; self.session.moments[self.page].thinking = $0 },
                     field("Trainer: what did you see?", moment?.note ?? "") { [weak self] in guard let self else { return }; self.session.moments[self.page].note = $0 }]
        }
        card.fill(rows + [row])
        replayText.preferredMaxLayoutWidth = max(card.bounds.width - 28, 0)
    }

    private func leaveReview() {
        session.save(for: folder)
        if let last = session.frames.last { show(last) }
        for m in crew where !m.isCarrying { m.reaching = nil }
        showResult("How it went", hidden.isShut ? "The source is in the container." : "The source is still out there.")
    }

    private func field(_ hint: String, _ text: String, _ changed: @escaping (String) -> Void) -> UITextField {
        let f = UITextField()
        f.attributedPlaceholder = NSAttributedString(string: hint, attributes: [.foregroundColor: UIColor.lightGray])
        f.text = text; f.textColor = .white; f.font = .preferredFont(forTextStyle: .subheadline); f.returnKeyType = .done
        f.backgroundColor = UIColor.white.withAlphaComponent(0.16); f.layer.cornerRadius = 10
        f.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1)); f.leftViewMode = .always
        f.heightAnchor.constraint(greaterThanOrEqualToConstant: 42).isActive = true
        f.addAction(UIAction { a in changed((a.sender as? UITextField)?.text ?? "") }, for: .editingChanged)
        f.addAction(UIAction { [weak self] _ in guard let self else { return }; self.session.save(for: self.folder) }, for: .editingDidEnd)
        f.addAction(UIAction { a in (a.sender as? UITextField)?.resignFirstResponder() }, for: .primaryActionTriggered)
        return f
    }

    private func show(_ f: LeadSession.Frame) {
        for (m, p) in zip(crew, f.people) { m.become(p) }
        hidden = HiddenSource(at: f.source, room: room, isShut: f.isShut)
        containerSpot = f.container; box3D.root.position = [f.container.x, 0, f.container.y]
        ball.position = f.source; ball.isEnabled = !f.isShut
    }

    private func play(_ dt: Double, _ you: SIMD3<Float>) {
        let before = crew.map(\.walked)
        if !isDragging { replay = min(replay + dt, max(replayEnd, replay)) ; slider.value = Float(replay) }
        guard let f = session.frame(at: replay) else { return }
        show(f)
        for (m, w) in zip(crew, before) { if abs(m.walked - w) > 1e-4 { m.pose(moving: true) } else { m.stand(you) } }
        let said = session.lines.filter { $0.t <= replay }.suffix(2).map { "\($0.who): \($0.text)" }.joined(separator: "\n")
        let text = "\(LeadSession.clock(replay))\n" + said
        if replayText.text != text { replayText.text = text }
    }

    /// Everything goes back to that moment, and you lead on from there. The old round stays saved
    private func goOn(from t: Double) {
        session.save(for: folder)
        guard let f = session.frame(at: t) else { return }
        session = session.cut(at: t)
        session.orders = 0; session.named = 0; session.unclear = 0; session.questions = 0; session.answered = 0      // counted from here on
        clock = t; lastSpoke = t; replayText.text = ""
        reveal.children.removeAll(); trail.children.removeAll()
        for k in session.readings { paint(k.rate, k.at) }
        show(f)
        ball.isEnabled = crew.contains(where: \.isCarrying)
        for m in crew { m.clear(); m.overLimit = m.dose > mission.limit; m.warned = false; m.isPushing = false; if !m.isCarrying { m.reaching = nil } }
        path = []; asked = nil; surprisedAt = nil; thinking = nil; lastDot = nil; lastPlace = nil; wrongTries = 0; explained = []; reasons = []
        phase = .lead
        diary = PlayLog(); jot("ROUND", "Went back to \(LeadSession.clock(t)) and went on from there. " + crew.map { "\($0.name) at \(spot($0.at))" }.joined(separator: ", "))
        showLead()
        say(enrico.isGone ? leona : enrico, "We're back where we were. What do you want to do differently?")
    }
}

/// The conversation on the card. Scroll up to read what was said earlier: it stays there until you scroll back down or say something
@MainActor private final class TalkLog: UIScrollView, UIScrollViewDelegate {
    private let stack = UIStackView()
    private var atEnd = true

    init() {
        super.init(frame: .zero)
        delegate = self
        stack.axis = .vertical; stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let inside = contentLayoutGuide, fits = heightAnchor.constraint(equalTo: stack.heightAnchor)
        fits.priority = .init(997)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: inside.topAnchor), stack.bottomAnchor.constraint(equalTo: inside.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: inside.leadingAnchor), stack.trailingAnchor.constraint(equalTo: inside.trailingAnchor),
            stack.widthAnchor.constraint(equalTo: frameLayoutGuide.widthAnchor, constant: -8),      // room for the scroll bar
            fits, heightAnchor.constraint(lessThanOrEqualToConstant: 150),                          // more would cover the room
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ lines: [LeadSession.Line]) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        atEnd = true
        lines.forEach(add)
    }

    func add(_ line: LeadSession.Line) {
        let label = PlanCard.text("\(line.who): \(line.text)", .subheadline, color: line.who == "You" ? .lightGray : .white)
        label.preferredMaxLayoutWidth = max(bounds.width - 8, 0)
        stack.addArrangedSubview(label)
        if line.who == "You" { atEnd = true }
        setNeedsLayout()
        if stack.arrangedSubviews.count > 1 { flashScrollIndicators() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard atEnd, !isTracking, !isDecelerating else { return }
        stack.layoutIfNeeded()
        let end = max(contentSize.height - bounds.height, 0)
        if abs(contentOffset.y - end) > 0.5 { contentOffset.y = end }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if isTracking || isDecelerating { atEnd = contentOffset.y >= contentSize.height - bounds.height - 12 }
    }
}
