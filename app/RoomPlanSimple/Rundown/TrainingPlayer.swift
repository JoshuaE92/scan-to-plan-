/*
Scan-to-Plan addition: the screen for a practice job inside Walkthrough (the job and the count: Training.swift).

The robot is the trainer: they stand in the room for the briefing, wait quietly on the card while you do it, and go over it afterward.
*/

import AVFoundation
import RealityKit
import RoomPlan
import UIKit
import simd

@MainActor final class TrainingPlayer {
    enum Stage { case brief, run, guess, review }
    let card = TrainingCard(), job: TrainingJob
    private(set) var stage = Stage.brief, run = TrainingRun()
    var onClose: (() -> Void)?
    var onStage: ((Stage) -> Void)?                      // you're put back at the way in, the stick comes and goes
    private let guide: RoomGuide, tour: TourGuide, solid: Entity, glow = Entity(), clicks = MeterSound(), tap = UINotificationFeedbackGenerator()
    private var page = 0, before: Double?
    private static let mutedKey = "rundownMuted"         // the same switch as the Rundown's
    private var muted = UserDefaults.standard.bool(forKey: mutedKey)

    init(job: TrainingJob, inputs: FactInputs, floor: HeatMapGrid, room: RoomLayout, peak: Double, solid: Entity, floorY: Float, captured: CapturedRoom) {
        self.job = job; self.solid = solid
        let spots = GuideSpots(room: room, floor: floor, peak: peak)
        tour = TourGuide(spots: spots, grid: RouteGrid(heat: floor, room: room))
        guide = RoomGuide(floorY: floorY, spots: spots)
        card.map.set(floor: floor, room: inputs.layout, peak: peak, job: job)
        solid.addChild(guide.root)
        // The object glows, but without a beam over the walls: finding your way to it is the point
        if let made = RundownHighlight.make(.objects([job.object.id]), room: captured, floorY: floorY)?.children.first { glow.addChild(made) }
        solid.addChild(glow)
        card.onMain = { [weak self] in self?.next() }
        card.onSide = { [weak self] in self?.side() }
        card.onClose = { [weak self] in self?.onClose?() }
        card.onSound = { [weak self] in self?.toggleSound() }
        card.map.onTap = { [weak self] in self?.guessed($0) }
    }

    func start() { Narrator.shared.begin(); show(.brief) }

    func end() {
        clicks.stop()
        Narrator.shared.end()
        card.removeFromSuperview()
        guide.root.removeFromParent()
        glow.removeFromParent()
    }

    /// Where you stand at the start: at the way in, looking into the room
    var firstLook: Float {
        let to = (tour.openView(from: job.start) ?? job.hottest) - job.start
        return atan2(-to.x, -to.y)
    }

    /// Where the trainer stands for the briefing, and how you look at them: high in the picture, over the card
    private lazy var speaker = tour.speaker(for: job.start, looking: SIMD2(-sin(firstLook), -cos(firstLook)))
    var briefingLook: (yaw: Float, pitch: Float) {
        guard let speaker else { return (firstLook, -0.1) }
        let to = speaker - job.start
        return (atan2(-to.x, -to.y), -atan2(TourGuide.eye - 0.8, simd_length(to)) - 0.2)
    }

    private func show(_ new: Stage) {
        stage = new
        glow.isEnabled = new == .run
        card.showsSound(!muted)
        switch new {
        case .brief:
            page = 0; run = TrainingRun()
            onStage?(new)
            brief()
        case .run:
            guide.finish()
            Narrator.shared.stop()                        // from here on you listen to the meter
            clicks.start()
            card.show(title: "Your job", text: "Check the \(job.name). It glows blue.", map: nil, main: nil, side: "Stop")
            onStage?(new)
        case .guess:
            clicks.stop()
            card.show(title: "You're out", text: "Before you see the map again: where was the radiation highest? Tap it.", map: .plain, main: nil, side: "Not sure")
            onStage?(new)
            say("You're out. Before you see the map again: where was the radiation highest? Tap it.")
        case .review: break
        }
    }

    private func brief() {
        let text = page == 0
            ? "I'm your trainer. Your job: check the \(job.name), then come back out this way. This is the survey map. Spend as little time as you can in orange and red."
            : "Remember the map: inside, it's gone. You only have a meter. Faster clicks mean more radiation, so turn away when it speeds up."
        card.show(title: "Briefing · \(page + 1) of 2", text: text, map: .survey, main: page == 0 ? "Next" : "Go in", side: page == 0 ? nil : "Back")
        guide.explain(RundownStep(text: text, target: .none, act: .tell), about: nil, at: speaker, route: nil, eye: [job.start.x, TourGuide.eye, job.start.y])
        say(text)
    }

    private func next() {
        switch stage {
        case .brief: if page == 0 { page = 1; brief() } else { show(.run) }
        case .review: before = run.dose; show(.brief)                     // the same job again
        default: break
        }
    }

    private func side() {
        switch stage {
        case .brief: page = 0; brief()
        case .run: show(.brief)
        case .guess: guessed(nil)
        case .review: onClose?()
        }
    }

    private func guessed(_ p: SIMD2<Float>?) {
        guard stage == .guess else { return }
        stage = .review
        card.map.path = run.path; card.map.guess = p
        let text = run.review(job, guess: p, before: before)
        card.show(title: "How it went", text: text, map: .review, main: "Try again", side: "Done")
        if run.dose <= job.wayDose * 1.2 { guide.cheer() }
        onStage?(.review)
        say(text)
    }

    /// Every frame. `rate` = the practice source where you stand
    func tick(_ dt: TimeInterval, at position: SIMD2<Float>, eye: SIMD3<Float>, rate: Double, in arView: ARView) {
        if stage == .run {
            clicks.tick(rate: rate, seconds: dt, muted: muted)
            RundownHighlight.pulse(glow, time: CACurrentMediaTime())
            if run.step(at: position, rate: rate, seconds: min(dt, 0.1), job: job) {
                tap.notificationOccurred(.success)
                if run.phase == .out { show(.guess) } else {
                    glow.isEnabled = false
                    guide.cheer()
                    card.show(title: "Your job", text: "Checked. Now get out the way you came in.", map: nil, main: nil, side: "Stop")
                    say("Checked. Now get out.")
                }
            }
        }
        guard card.frame.height > 0, let menu = guide.menuPlace(in: arView, feet: CGPoint(x: arView.bounds.maxX - 52, y: card.frame.minY)) else { return }
        guide.tick(menu: menu, door: job.start, eye: eye, busy: true)
    }

    private func say(_ text: String) {
        guard !muted else { return }
        Narrator.shared.say(RundownStep(text: text, target: .none).spoken)
    }

    private func toggleSound() {
        muted.toggle()
        UserDefaults.standard.set(muted, forKey: Self.mutedKey)
        card.showsSound(!muted)
        if muted { Narrator.shared.stop() }
    }
}

// MARK: - The meter

/// Clicks at random moments, like a real one: only how often they come on average says something
@MainActor final class MeterSound {
    private let engine = AVAudioEngine(), node = AVAudioPlayerNode(), buzz = UIImpactFeedbackGenerator(style: .light)
    private var click: AVAudioPCMBuffer?, sinceBuzz = 0.0

    init() {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1), let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 260) else { return }
        b.frameLength = 260
        for i in 0..<260 { b.floatChannelData?[0][i] = sin(Float(i) * 0.45) * exp(-Float(i) / 45) * 0.7 }
        click = b
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
    }

    func start() {
        buzz.prepare()
        guard click != nil, !engine.isRunning else { return }
        do { try engine.start(); node.play() } catch { print("meter sound: \(error)") }       // without it the number and the buzz still work
    }

    func stop() { node.stop(); engine.stop() }

    func tick(rate: Double, seconds dt: Double, muted: Bool) {
        sinceBuzz += dt
        guard Double.random(in: 0..<1) < MeterClicks.perSecond(rate) * dt else { return }
        if !muted, engine.isRunning, let click { node.scheduleBuffer(click) }
        if sinceBuzz > 0.12 { buzz.impactOccurred(intensity: 0.6); sinceBuzz = 0 }
    }
}

// MARK: - The card

final class TrainingCard: UIView {
    enum Map { case plain, survey, review }
    let map = TrainingMap()
    var onMain: (() -> Void)?, onSide: (() -> Void)?, onClose: (() -> Void)?, onSound: (() -> Void)?
    private let title = UILabel(), text = UILabel(), key = UILabel()
    private lazy var sound = icon("speaker.wave.2.fill", "Sound") { [weak self] in self?.onSound?() }
    private lazy var close = icon("xmark", "Close") { [weak self] in self?.onClose?() }
    private lazy var main = pill(RouteLayer.routeColor) { [weak self] in self?.onMain?() }
    private lazy var side = pill(.darkGray) { [weak self] in self?.onSide?() }

    init() {
        super.init(frame: .zero)
        maximumContentSizeCategory = .accessibilityMedium
        backgroundColor = UIColor.black.withAlphaComponent(0.8)
        layer.cornerRadius = 18
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = UIColor.white.withAlphaComponent(0.7)
        text.font = .preferredFont(forTextStyle: .body)
        text.adjustsFontForContentSizeCategory = true
        text.textColor = .white
        text.numberOfLines = 0
        key.font = .systemFont(ofSize: 12, weight: .medium)
        key.textColor = UIColor.white.withAlphaComponent(0.8)
        key.numberOfLines = 0
        let gap = UIView()
        gap.setContentHuggingPriority(.init(1), for: .horizontal)
        let top = UIStackView(arrangedSubviews: [title, gap, sound, close]), bottom = UIStackView(arrangedSubviews: [side, main])
        top.alignment = .center
        bottom.spacing = 8; bottom.distribution = .fillEqually
        let stack = UIStackView(arrangedSubviews: [top, text, map, key, bottom])
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let tall = map.heightAnchor.constraint(equalToConstant: 230)
        tall.priority = .defaultHigh                                        // very large text: the map gives way first
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8), stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14), stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14), tall,
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(title t: String, text s: String, map kind: Map?, main m: String?, side d: String?) {
        title.text = t
        text.text = s.unbrokenUnits
        map.isHidden = kind == nil
        if let kind { map.kind = kind }
        switch kind {
        case .survey: key.text = "SIMULATED, practice source · White: way in · Blue: your job"
        case .review: key.text = "SIMULATED, practice source · White: you · Purple: the app's way" + (map.guess == nil ? "" : " · Ring: your guess")
        default: key.text = nil
        }
        key.isHidden = key.text == nil
        main.configuration?.title = m; main.isHidden = m == nil
        side.configuration?.title = d; side.isHidden = d == nil
    }

    func showsSound(_ on: Bool) { sound.configuration?.image = UIImage(systemName: on ? "speaker.wave.2.fill" : "speaker.slash.fill") }

    private func pill(_ color: UIColor, _ action: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.filled()
        c.baseBackgroundColor = color; c.baseForegroundColor = .white; c.cornerStyle = .capsule
        let b = UIButton(configuration: c, primaryAction: UIAction { _ in action() })
        b.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return b
    }

    private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.plain()
        c.image = UIImage(systemName: name); c.baseForegroundColor = .white; c.contentInsets = .zero
        let b = UIButton(configuration: c, primaryAction: UIAction { _ in action() })
        b.accessibilityLabel = label
        b.widthAnchor.constraint(equalToConstant: 44).isActive = true
        b.heightAnchor.constraint(equalToConstant: 44).isActive = true
        return b
    }
}

/// The room from above: walls and objects, and what the moment allows you to see
final class TrainingMap: UIView {
    var kind = TrainingCard.Map.plain { didSet { setNeedsDisplay() } }
    var path: [SIMD2<Float>] = [], guess: SIMD2<Float>?
    var onTap: ((SIMD2<Float>) -> Void)?
    private var floor: HeatMapGrid?, room = RoomLayout(), peak = 1.0, job: TrainingJob?, low = SIMD2<Float>.zero, high = SIMD2<Float>(1, 1)

    init() {
        super.init(frame: .zero)
        backgroundColor = .clear
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityLabel = "Map of the room from above"
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func set(floor: HeatMapGrid, room: RoomLayout, peak: Double, job: TrainingJob) {
        self.floor = floor; self.room = room; self.peak = max(peak, 0.001); self.job = job
        let cells = floor.inside.indices.filter { floor.inside[$0] }.map { floor.cellCenter(col: $0 % floor.width, row: $0 / floor.width) }
        guard let first = cells.first else { return }
        low = cells.reduce(first, simd_min) - 0.3; high = cells.reduce(first, simd_max) + 0.3
    }

    private var pointsPerMeter: CGFloat { min(bounds.width / CGFloat(high.x - low.x), bounds.height / CGFloat(high.y - low.y)) }
    private var corner: CGPoint { CGPoint(x: (bounds.width - CGFloat(high.x - low.x) * pointsPerMeter) / 2, y: (bounds.height - CGFloat(high.y - low.y) * pointsPerMeter) / 2) }
    private func screen(_ p: SIMD2<Float>) -> CGPoint { CGPoint(x: corner.x + CGFloat(p.x - low.x) * pointsPerMeter, y: corner.y + CGFloat(p.y - low.y) * pointsPerMeter) }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        guard pointsPerMeter > 0 else { return }
        let at = g.location(in: self)
        onTap?(SIMD2(Float((at.x - corner.x) / pointsPerMeter), Float((at.y - corner.y) / pointsPerMeter)) + low)
    }

    override func draw(_ rect: CGRect) {
        guard let floor, let job, let c = UIGraphicsGetCurrentContext() else { return }
        let side = CGFloat(floor.resolution) * pointsPerMeter + 0.5                 // a hair more, or lines show between the squares
        for i in floor.inside.indices where floor.inside[i] {
            let p = screen(floor.cellCenter(col: i % floor.width, row: i / floor.width))
            if kind == .plain { c.setFillColor(UIColor(white: 0.3, alpha: 1).cgColor) } else {
                let rgb = RadiationBands.rgb[RadiationBands.band(forFractionOfPeak: Double(floor.values[i]) / peak)]
                c.setFillColor(UIColor(red: rgb.x, green: rgb.y, blue: rgb.z, alpha: 1).cgColor)
            }
            c.fill(CGRect(x: p.x - side / 2, y: p.y - side / 2, width: side, height: side))
        }
        for o in room.objects {
            let x = o.axisX * o.halfWidth, z = o.axisZ * o.halfDepth
            c.addLines(between: [o.center + x + z, o.center + x - z, o.center - x - z, o.center - x + z].map(screen))
            c.closePath()
            c.setFillColor(UIColor(white: 0, alpha: 0.45).cgColor); c.fillPath()
        }
        line(room.wallSegmentsWithDoorways().map { [$0.a, $0.b] }, .white, 2.5, c)
        if kind != .plain {
            let o = job.object, half = o.size / 2
            let corners = [SIMD4<Float>(half.x, 0, half.z, 1), [half.x, 0, -half.z, 1], [-half.x, 0, -half.z, 1], [-half.x, 0, half.z, 1]].map { let q = o.transform * $0; return screen(SIMD2(q.x, q.z)) }
            c.addLines(between: corners); c.closePath()
            c.setFillColor(UIColor.systemBlue.cgColor); c.setStrokeColor(UIColor.white.cgColor); c.setLineWidth(1.5)
            c.drawPath(using: .fillStroke)
        }
        if kind == .review {
            line([job.way], RouteLayer.routeColor, 3, c)
            line([path], .black, 5, c); line([path], .white, 2.5, c)
        }
        dot(job.start, 6, .white, c)
        if kind == .review, let guess {
            let p = screen(guess)
            c.setLineWidth(3); c.setStrokeColor(UIColor.black.cgColor); c.strokeEllipse(in: CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20))
            c.setLineWidth(1.5); c.setStrokeColor(UIColor.white.cgColor); c.strokeEllipse(in: CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20))
        }
    }

    private func line(_ lines: [[SIMD2<Float>]], _ color: UIColor, _ width: CGFloat, _ c: CGContext) {
        c.setStrokeColor(color.cgColor); c.setLineWidth(width); c.setLineCap(.round); c.setLineJoin(.round)
        for l in lines where l.count > 1 { c.addLines(between: l.map(screen)); c.strokePath() }
    }

    private func dot(_ at: SIMD2<Float>, _ r: CGFloat, _ color: UIColor, _ c: CGContext) {
        let p = screen(at)
        c.setFillColor(UIColor.black.cgColor); c.fillEllipse(in: CGRect(x: p.x - r - 1.5, y: p.y - r - 1.5, width: 2 * r + 3, height: 2 * r + 3))
        c.setFillColor(color.cgColor); c.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
    }
}
