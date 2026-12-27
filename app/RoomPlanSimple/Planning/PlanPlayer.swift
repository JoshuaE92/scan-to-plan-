/*
Scan-to-Plan addition: "Get the source out" on the phone (Play the plan, PRD S8).

What shows where, so it never becomes a wall of numbers:
  In the room      only things that have a real spot in it: the person, the pole, the source, the container, the way in, and the floor
                   colors that move with the source. No floating text.
  On the card      one thing at a time: where does the container go -> Play -> what's happening and their dose -> why it breaks and the fixes.
  Change numbers   everything else, hidden until you ask.
The Workspace puts its own buttons and layers away while this is open, like it does for the Rundown.

The math is SourceRetrieval.swift, the figures are PlanFigures.swift (both shared with the Mac preview). This file is PlanStage (3D),
PlanCard (the card) and PlanPlayer (what happens when). The source is MADE UP and much stronger than the scan's own simulated
survey, whose dose would never reach a limit. Everything is SIMULATED; under the limit here is not a clearance to go in.
*/

import RealityKit
import UIKit
import simd

private extension String { var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() } }
private func sv(_ microSv: Double) -> String { DoseWords.whole(microSv) }       // the one unit on every screen: µSv

// MARK: - In the room

/// Everything sits in the scan's frame, `floorY` up, so it moves and scales with the room.
@MainActor final class PlanStage {
    static let name = "PlanStage"
    static let stripes = [EquipmentModels.color(0.20, 0.45, 0.95), EquipmentModels.color(0.15, 0.70, 0.45), EquipmentModels.color(0.75, 0.30, 0.85), EquipmentModels.color(0.98, 0.80, 0.20)]
    let root = Entity()
    private let heat: HeatMapGrid, room: RoomLayout
    private let source = PlanFigures.source(), box = PlanFigures.container(), doorMark = Entity(), waitMark = Entity(), glow: ModelEntity
    private var people: [PersonFigure] = [], walked: [[Float]] = [], gathered: [Float] = []     // meters: all along, and just to the waiting spot
    var menu: (() -> Transform?)?                                           // the robot's place on the screen, in the room's frame
    private var came: [Double] = []                                         // when each of them started flying in
    private var texture: TextureResource?, glowKey = "", glowAt = 0.0
    private var run: RetrievalRun?, plan: RetrievalPlan?, speed = 0.5, limit = 1000.0
    private var sourceNow: (at: SIMD2<Float>, inContainer: Bool)?

    init(heat: HeatMapGrid, room: RoomLayout, floorY: Float) {
        self.heat = heat; self.room = room
        let w = Float(heat.width) * heat.resolution, d = Float(heat.height) * heat.resolution
        glow = ModelEntity(mesh: .generatePlane(width: w, depth: d), materials: [])
        glow.position = [heat.originX + w / 2, 0.025, heat.originZ + d / 2]
        glow.isEnabled = false
        RoomModelBuilder.setDrawOrder(glow, 1)                              // on the floor, under the see-through walls
        root.name = Self.name
        root.position.y = floorY
        for (i, halo) in source.children.enumerated() { if let halo = halo as? ModelEntity { RoomModelBuilder.setDrawOrder(halo, 100_010 + Int32(i)) } }
        // Rings on the floor. Green: the way in. Blue: where they wait, if you chose a spot
        for (mark, color) in [(doorMark, EquipmentModels.color(0.20, 0.85, 0.40)), (waitMark, EquipmentModels.color(0.25, 0.60, 1.0))] {
            for k in 0..<20 {
                let a = Float(k) / 20 * 2 * .pi, dot = EquipmentModels.box([0.11, 0.03, 0.06], at: [cos(a) * 0.32, 0.04, sin(a) * 0.32], color)
                dot.orientation = simd_quatf(angle: -a + .pi / 2, axis: [0, 1, 0])
                mark.addChild(dot)
            }
        }
        for e in [glow, source, box.root, doorMark, waitMark] { root.addChild(e) }
        box.root.isEnabled = false
    }

    private func show(_ crew: [PersonFigure]) {
        let facing = people.first?.root.orientation                         // new figures keep looking where the old one looked
        clearPeople()
        people = crew
        for p in people { RoomModelBuilder.setDrawOrder(p.shadow, 2); if let facing { p.root.orientation = facing }; root.addChild(p.root); root.addChild(p.poleEntity) }
    }

    /// Before Play: the crew stands at the way in and waits for you. `eye` = your camera (world), `spot` = what you just tapped, they look at it.
    /// `cheer` 0...1 = the moment after you press Play
    func wait(eye: SIMD3<Float>, spot: SIMD2<Float>?, cheer: Float = 0) {
        guard let plan else { return }
        let look = spot.map { SIMD3($0.x, 0.1, $0.y) } ?? root.convert(position: eye, from: nil)
        for (k, p) in people.enumerated() {
            let side = (Float(k) - Float(people.count - 1) / 2) * 0.6, time = CACurrentMediaTime() + Double(k) * 1.3
            var go: SIMD2<Float>?
            if cheer > 0.6, let run {                                       // done cheering: turn to where the job starts
                let start = run.people[k].now(0).at, ahead = run.people[k].now(1).at - start
                go = simd_length(ahead) > 0.05 ? ahead : plan.source - start
            }
            p.root.isEnabled = !tooClose([plan.door.x, plan.door.y + side])
            // New here: they fly in from the menu, where the first one was standing. The others follow
            if came.count <= k { came.append(CACurrentMediaTime() + 0.35 * Double(k)) }
            let land = SIMD3(plan.door.x, 0, plan.door.y + side)
            if !UIAccessibility.isReduceMotionEnabled,
               case let s = Float((CACurrentMediaTime() - came[k]) / Flight.seconds), s < 1, let menu = menu?() {
                let leg = Flight.leg(max(s, 0), from: menu, to: Transform(translation: land), eye: root.convert(position: eye, from: nil))
                p.root.isEnabled = s >= 0
                p.fly(through: leg.now, ahead: leg.ahead, time: time)
                continue
            }
            p.wait(at: [plan.door.x, 0, plan.door.y + side], look: look, facing: go, time: time, cheer: max(0, min(1, cheer * 1.15 - Float(k) * 0.05)))
        }
    }

    /// Before there's a run: just where things are
    func place(_ plan: RetrievalPlan, hasContainer: Bool) {
        self.plan = plan; run = nil
        show([PersonFigure(stripe: Self.stripes[0], poppy: true)])
        source.isEnabled = true; source.position = [plan.source.x, 0.1, plan.source.y]
        doorMark.position = [plan.door.x, 0, plan.door.y]
        waitMark.isEnabled = plan.crew > 1 && plan.waitingSpot != nil
        if let w = plan.waitingSpot { waitMark.position = [w.x, 0, w.y] }
        box.root.isEnabled = hasContainer; box.root.position = [plan.container.x, 0, plan.container.y]
        box.lid.position = [0, 0.62, 0]; box.lid.isEnabled = true
        paintFloor(plan.source, inContainer: false)
    }

    func load(_ run: RetrievalRun, _ plan: RetrievalPlan, speed: Double) {
        place(plan, hasContainer: true)
        self.run = run; self.speed = speed; limit = run.limit
        came = Array(came.prefix(run.people.count))
        // The first one is Poppy, who flew in from the menu and flies back when the plan closes
        show(run.people.map { PersonFigure(stripe: Self.stripes[($0.number - 1) % 4], poppy: $0.number == 1) })
        walked = run.people.map { p in
            p.keyframes.indices.reduce(into: [Float]()) { $0.append($1 == 0 ? 0 : $0[$1 - 1] + simd_distance(p.keyframes[$1 - 1].position, p.keyframes[$1].position)) }
        }
        gathered = run.people.enumerated().map { k, p in p.keyframes.firstIndex { $0.step != .gathering }.map { walked[k][$0] } ?? 0 }
        if let at = run.people.last?.keyframes.first(where: { $0.step == .waiting })?.position { waitMark.position = [at.x, 0, at.y] }       // the free floor closest to your tap
        show(0)
    }

    private func clearPeople() {
        for p in people { p.root.removeFromParent(); p.poleEntity.removeFromParent() }
        people = []
    }

    /// Set while someone stands in the room (Walkthrough): a figure right in your face isn't drawn, or you'd see it from the inside
    var you: SIMD2<Float>?
    private func tooClose(_ p: SIMD2<Float>) -> Bool { you.map { simd_distance($0, p) < 0.6 } ?? false }

    /// Everything as it is `t` seconds after Play
    func show(_ t: Double) {
        guard let run, let plan else { return }
        let (s, inside) = run.sourceNow(t), end = run.source.last!.time
        var height: Float = 0.08
        if let who = run.people.first(where: { [.carrying, .puttingAway].contains($0.now(t).step) }) {
            height = RetrievalRun.carryHeight(at: t, in: room) { let u = min(max($0, 0), end - 0.01); return (who.now(u).at, run.sourceNow(u).at) }
            if t > end - plan.putAwaySeconds {                              // up over the rim, then down into it
                let f = Float((t - (end - plan.putAwaySeconds)) / plan.putAwaySeconds)
                height += (1 - height) * min(f * 2, 1) * (f < 0.8 ? 1 : (1 - f) / 0.2 * 0.6 + 0.4)
            }
        }
        source.isEnabled = !inside
        source.position = [s.x, height, s.y]
        box.lid.isEnabled = inside || t < end - plan.putAwaySeconds         // open while it goes in
        for (k, p) in run.people.enumerated() { pose(people[k], p, k, t, source: [s.x, height, s.y], run: run) }
        paintFloor(s, inContainer: inside)
    }

    private func pose(_ figure: PersonFigure, _ p: RetrievalPerson, _ k: Int, _ t: Double, source: SIMD3<Float>, run: RetrievalRun) {
        // On the way to the waiting spot they go one behind the other, 1.2 s apart. Only drawn that way: the numbers have them side by side
        let behind = max(t - Double(k) * 1.2, 0), t = p.now(behind).step == .gathering ? behind : t
        let q = p.now(t), frames = p.keyframes, last = frames.last!.time
        var at = q.at, pace: Float = 0, far = walked[k][q.index]
        if q.index + 1 < frames.count {
            let d = simd_distance(frames[q.index].position, frames[q.index + 1].position)
            far += d * q.part
            if d > 1e-4 { pace = Float(speed) }
        }
        // Facing: averaged over 1.4 s so nobody snaps around. Working: towards the source. Carrying: the way they walk, turned a little to the pole
        func face(_ u: Double) -> SIMD2<Float> {
            let u = min(max(u, 0), last), w = p.now(u), pole = simd_normalize(run.sourceNow(u).at - w.at + SIMD2(1e-4, 0))
            let go = p.now(min(u + 0.4, last)).at - p.now(max(u - 0.4, 0)).at, ahead = simd_length(go) > 0.05 ? simd_normalize(go) : pole
            if [.pickingUp, .grabbing, .settingDown, .puttingAway].contains(w.step) { return pole }
            return w.step == .carrying ? simd_normalize(ahead + pole * 0.45 + SIMD2(1e-4, 0)) : ahead
        }
        let ahead = (0..<9).reduce(SIMD2<Float>.zero) { $0 + face(t + (Double($1) / 8 - 0.5) * 1.4) }
        // More than one person: they wait and stand next to each other, not inside each other
        let slot = SIMD2<Float>(0, (Float(k) - Float(run.people.count - 1) / 2) * 0.6)
        // At a chosen spot person 1 leaves right away, so the others share the ring: just one of them stands right on it
        let ring = plan?.waitingSpot == nil ? slot : SIMD2<Float>(0, k == 0 ? 0 : (Float(k - 1) - Float(run.people.count - 2) / 2) * 0.5)
        if q.step == .gathering { at += slot * max(0, 1 - far) + ring * max(0, 1 - (gathered[k] - far)) }
        if q.step == .waiting || q.step == .walkingIn { at += ring * max(0, 1 - (far - gathered[k]) / 2) }
        if q.step == .out || q.step == .walkingOut { at += slot * max(0, 1 - (walked[k].last! - far)) }
        let working = [.pickingUp, .grabbing, .carrying, .settingDown, .puttingAway].contains(q.step)
        figure.pose(at: [at.x, 0, at.y], heading: simd_length(ahead) > 1e-3 ? simd_normalize(ahead) : SIMD2(1, 0), walked: far, speed: pace,
                    poleTo: working ? source : nil, busy: Float(t))
        figure.alarm(q.dose > limit * 1.0001)
        figure.root.isEnabled = q.step != .out && !tooClose(at)                              // they left; the dose is only counted up to the way in
    }

    /// The radiation on the floor right now, from the same formula and walls as the engine. A new picture at most 10 times a second
    private func paintFloor(_ s: SIMD2<Float>, inContainer: Bool) {
        guard let plan else { return }
        sourceNow = (s, inContainer)
        let key = String(format: "%.2f %.2f %.0f", s.x, s.y, plan.sourceRateAt1m) + "\(inContainer)", now = CACurrentMediaTime()
        guard key != glowKey, glowKey.isEmpty || now - glowAt > 0.1 else { return }
        glowKey = key; glowAt = now
        let w = heat.width, h = heat.height, heat = heat, room = room
        let strength = plan.sourceRateAt1m * (inContainer ? LeadShield.transmission(thickness: plan.containerLead) : 1)
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        pixels.withUnsafeMutableBufferPointer { b in
            nonisolated(unsafe) let out = b
            DispatchQueue.concurrentPerform(iterations: h) { row in
                for col in 0..<w where heat.inside[row * w + col] {
                    let p = heat.cellCenter(col: col, row: row), r = max(Double(simd_distance(p, s)), RadiationPhysics.minDistance)
                    let c = Self.color(strength * room.transmission(from: SIMD3(s.x, 1, s.y), to: SIMD3(p.x, 1, p.y)) / (r * r)), i = (row * w + col) * 4
                    for k in 0..<3 { out[i + k] = UInt8(c[k] * c.w * 255) }
                    out[i + 3] = UInt8(c.w * 255)
                }
            }
        }
        guard let data = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return }
        if let texture { try? texture.replace(withImage: image, options: .init(semantic: .color)); return }
        guard let new = try? TextureResource.generate(from: image, options: .init(semantic: .color)) else { return }
        texture = new
        var m = UnlitMaterial()
        m.color = .init(tint: .white, texture: .init(new))
        m.blending = .transparent(opacity: 1.0)
        glow.model?.materials = [m]
        glow.isEnabled = true
    }

    /// uSv/h where someone else stands right now (you, in Walkthrough), by the same formula as the floor colors
    func doseRate(at p: SIMD2<Float>) -> Double {
        guard let plan, let s = sourceNow else { return 0 }
        let r = max(Double(simd_distance(p, s.at)), RadiationPhysics.minDistance), strength = plan.sourceRateAt1m * (s.inContainer ? LeadShield.transmission(thickness: plan.containerLead) : 1)
        return strength * room.transmission(from: SIMD3(s.at.x, 1, s.at.y), to: SIMD3(p.x, 1, p.y)) / (r * r)
    }

    /// uSv/h -> color and opacity: one step per factor of ten, from 10 (pale yellow) to 100,000 (dark red). Same scale as the Mac preview
    nonisolated static func color(_ v: Double) -> SIMD4<Double> {
        let bands: [SIMD4<Double>] = [[1, 0.93, 0.45, 0.8], [1, 0.75, 0.2, 0.85], [0.97, 0.47, 0.1, 0.9], [0.82, 0.13, 0.1, 0.92], [0.42, 0.02, 0.18, 0.95]]
        guard v >= 10 else { return .zero }
        let l = min(log10(v / 10), 4), i = min(Int(l), 3)
        return bands[i] + (bands[i + 1] - bands[i]) * (l - Double(i))
    }
}

extension RetrievalPerson {
    /// Where they are, their dose and what they're doing at a moment. `index` = the keyframe before it, `part` = how far to the next one
    func now(_ t: Double) -> (at: SIMD2<Float>, dose: Double, step: RetrievalStep, index: Int, part: Float) {
        guard let n = keyframes.firstIndex(where: { $0.time > t }) else { let l = keyframes.last!; return (l.position, l.dose, .out, keyframes.count - 1, 0) }
        guard n > 0 else { return (keyframes[0].position, 0, keyframes[0].step, 0, 0) }
        let a = keyframes[n - 1], b = keyframes[n], f = (t - a.time) / (b.time - a.time)
        return (a.position + (b.position - a.position) * Float(f), a.dose + (b.dose - a.dose) * f, a.step, n - 1, Float(f))
    }
}

extension RetrievalRun {
    func sourceNow(_ t: Double) -> (at: SIMD2<Float>, inContainer: Bool) {
        guard let n = source.firstIndex(where: { $0.time > t }), n > 0 else { let l = t <= 0 ? source[0] : source.last!; return (l.position, l.inContainer) }
        let a = source[n - 1], b = source[n]
        return (a.position + (b.position - a.position) * Float((t - a.time) / (b.time - a.time)), false)
    }
}

// MARK: - The card

/// Shows one state at a time; PlanPlayer decides which.
extension UIFont {
    /// As big as the person set it, up to the size that still fits a card. (A button's title doesn't follow its card's limit by itself.)
    static func capped(_ style: TextStyle) -> UIFont {
        let wanted = UIApplication.shared.preferredContentSizeCategory
        return preferredFont(forTextStyle: style, compatibleWith: UITraitCollection(preferredContentSizeCategory: wanted > .accessibilityMedium ? .accessibilityMedium : wanted))
    }
}

@MainActor final class PlanCard: UIView {
    private let stack = UIStackView()

    init() {
        super.init(frame: .zero)
        overrideUserInterfaceStyle = .dark
        maximumContentSizeCategory = .accessibilityMedium
        backgroundColor = UIColor.black.withAlphaComponent(0.8)
        layer.cornerRadius = 18
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()                                         // only scrolls when it doesn't fit (sideways, or large text)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = false
        scroll.showsVerticalScrollIndicator = true
        scroll.addSubview(stack)
        addSubview(scroll)
        let inside = scroll.contentLayoutGuide, fits = scroll.heightAnchor.constraint(equalTo: stack.heightAnchor)
        fits.priority = .init(998)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: inside.topAnchor), stack.bottomAnchor.constraint(equalTo: inside.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: inside.leadingAnchor), stack.trailingAnchor.constraint(equalTo: inside.trailingAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor), fits,
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func fill(_ rows: [UIView], alarm: Bool = false) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rows.forEach(stack.addArrangedSubview)
        for case let l as UILabel in rows { l.preferredMaxLayoutWidth = max(bounds.width - 28, 0) }     // so text on two lines gets its height right away
        layer.borderWidth = alarm ? 2 : 0
        layer.borderColor = UIColor.systemRed.cgColor
        UIAccessibility.post(notification: .layoutChanged, argument: rows.first)
    }

    static func text(_ s: String, _ style: UIFont.TextStyle = .subheadline, bold: Bool = false, color: UIColor = .white) -> UILabel {
        let l = UILabel()
        l.text = s.unbrokenUnits
        let base = UIFont.preferredFont(forTextStyle: style)
        l.font = bold ? UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: UIFont.preferredFont(forTextStyle: style, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize, weight: .semibold)) : base
        l.adjustsFontForContentSizeCategory = true
        l.textColor = color
        l.numberOfLines = 0
        return l
    }

    static func header(_ title: String, color: UIColor = .white, close: @escaping () -> Void) -> UIView {
        let x = symbol("xmark", "Close", close)
        let row = UIStackView(arrangedSubviews: [text(title, .headline, color: color), x])
        row.alignment = .center
        return row
    }

    static func symbol(_ name: String, _ label: String, _ action: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.plain()
        c.image = UIImage(systemName: name)
        c.baseForegroundColor = .white
        c.contentInsets = .zero
        let b = UIButton(configuration: c, primaryAction: UIAction { _ in action() })
        b.accessibilityLabel = label
        b.widthAnchor.constraint(equalToConstant: 44).isActive = true
        b.heightAnchor.constraint(equalToConstant: 44).isActive = true
        b.setContentHuggingPriority(.required, for: .horizontal)
        return b
    }

    static func button(_ title: String, _ image: String? = nil, main: Bool = false, _ action: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.filled()
        c.title = title
        c.image = image.flatMap { UIImage(systemName: $0) }
        c.imagePadding = 8
        c.baseForegroundColor = .white
        c.baseBackgroundColor = main ? RouteLayer.routeColor : UIColor.white.withAlphaComponent(0.16)
        c.background.cornerRadius = 12
        c.titleTextAttributesTransformer = .init { var a = $0; a.font = .capped(.headline); return a }
        let b = UIButton(configuration: c, primaryAction: UIAction { _ in action() })
        b.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        return b
    }

    /// The small print: one short line, always there. Tap it and the rest opens under it.
    static func more(_ title: String, _ rows: [UIView]) -> UIView {
        let inside = UIStackView(arrangedSubviews: rows)
        inside.axis = .vertical; inside.spacing = 8; inside.isHidden = true
        var c = UIButton.Configuration.plain()
        c.title = title
        c.image = UIImage(systemName: "chevron.right")
        c.imagePlacement = .trailing; c.imagePadding = 6
        c.preferredSymbolConfigurationForImage = .init(textStyle: .caption2)
        c.baseForegroundColor = .lightGray
        c.contentInsets = .zero
        c.titleTextAttributesTransformer = .init { var a = $0; a.font = .capped(.footnote); return a }
        let b = UIButton(configuration: c)
        b.contentHorizontalAlignment = .leading
        b.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        b.accessibilityHint = "Shows the details"
        b.addAction(UIAction { [weak b, weak inside] _ in
            guard let b, let inside else { return }
            inside.isHidden.toggle()
            b.configuration?.image = UIImage(systemName: inside.isHidden ? "chevron.right" : "chevron.down")
        }, for: .touchUpInside)
        let all = UIStackView(arrangedSubviews: [b, inside])
        all.axis = .vertical; all.spacing = 4
        return all
    }

    /// Two buttons side by side
    static func side(_ views: [UIView]) -> UIView {
        let s = UIStackView(arrangedSubviews: views)
        s.spacing = 8; s.distribution = .fillEqually
        return s
    }

    /// What the floor colors mean (PlanStage.color)
    static func key() -> UIView {
        let strip = KeyStrip()
        strip.heightAnchor.constraint(equalToConstant: 8).isActive = true
        let row = UIStackView(arrangedSubviews: [text("Floor", .caption1, color: .lightGray), text("10", .caption1), strip, text("100,000 µSv/h", .caption1)])
        row.spacing = 8; row.alignment = .center
        for l in [row.arrangedSubviews[0], row.arrangedSubviews[1], row.arrangedSubviews[3]] {
            l.setContentHuggingPriority(.required, for: .horizontal); l.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        row.isAccessibilityElement = true
        row.accessibilityLabel = "Floor colors: pale yellow is 10 microsieverts per hour, dark red is 100,000"
        return row
    }

    private final class KeyStrip: UIView {
        override class var layerClass: AnyClass { CAGradientLayer.self }
        override init(frame: CGRect) {
            super.init(frame: frame)
            let g = layer as! CAGradientLayer
            g.startPoint = CGPoint(x: 0, y: 0.5); g.endPoint = CGPoint(x: 1, y: 0.5); g.cornerRadius = 4
            g.colors = (0...4).map { let c = PlanStage.color(10 * pow(10, Double($0))); return UIColor(red: c.x, green: c.y, blue: c.z, alpha: 1).cgColor }
        }
        required init?(coder: NSCoder) { fatalError("not used") }
    }

    /// Words on the left, a value on the right
    static func pair(_ left: UILabel, _ right: UILabel) -> UIStackView {
        right.textAlignment = .right
        right.setContentCompressionResistancePriority(.required, for: .horizontal)
        right.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [left, right])
        row.spacing = 12
        return row
    }
}

// MARK: - What happens when

@MainActor final class PlanPlayer: RoomPlayer {
    static let curies = 120.0                                               // the made-up source, the same as in the Mac preview
    static let ratePerCurie = 2900.0                                        // uSv/h at 1 m per Ci, Cs-137 (docs/SOURCES.md)

    enum Target: Int { case container, source, door, waiting }

    let card = PlanCard(), stage: PlanStage
    var stageRoot: Entity { stage.root }
    /// Where the crew flies in from, and the way in, where the first one flies back from
    var menu: (() -> Transform?)? { get { stage.menu } set { stage.menu = newValue } }
    var wayIn: SIMD2<Float> { plan.door }
    /// Where the one who's busy is right now, to keep an eye on them. nil = it isn't playing
    /// Where the job happens: where it lies, and where it goes
    var places: [SIMD2<Float>] { [plan.source, plan.container] }
    var busyAt: SIMD2<Float>? {
        guard playing, let run else { return nil }
        return (run.people.map { $0.now(time) }.first { ![.waiting, .out].contains($0.step) })?.at
    }
    /// For whoever stands in the room while it plays: how fast time runs (0 = paused) and the limit per person
    var pace: Double { playing && cheerLeft <= 0 ? rate : 0 }
    var limit: Double { settings.doseLimitMicroSv }

    /// The plan of a room, the same whether you look at it in Workspace or stand inside. nil = no readings, or the hot spot can't be reached
    static func open(scan folder: URL, tags: [Tag], equipment: [EquipmentPlacement], floorY: Float, door: SIMD2<Float>, objective: SIMD2<Float>? = nil, keeps: Bool,
                     practice: Bool = false) -> PlanPlayer? {
        guard let heat = try? SurveyFiles.readJSON(HeatMapGrid.self, from: folder.appendingPathComponent("heatmap.json")),
              let layout = try? RoomLayout.load(from: folder.appendingPathComponent("room.json")) else { return nil }
        let bare = layout.avoiding(tags), safe = bare.avoiding(equipment), file = folder.appendingPathComponent(RetrievalFile.name), saved = try? SurveyFiles.readJSON(RetrievalFile.self, from: file)
        if practice {                                                       // Plan it yourself: the job comes from the saved plan
            guard let saved else { return nil }
            let new = PlanPlayer(heat: heat, room: safe, floorY: floorY, door: door, source: saved.plan.source, lesson: Lesson(saved: saved))
            new.machines = equipment; new.bare = bare
            return new
        }
        // The way in and the hot spot are the route's, so both plans talk about the same room
        guard let hot = objective ?? RouteGrid(heat: heat, room: safe).planMission(entry: door, objective: nil)?.objective else { return nil }
        let save = { (kept: RetrievalFile?) -> Bool in
            do {
                if let kept { try SurveyFiles.writeJSON(kept, to: file) } else { try FileManager.default.removeItem(at: file) }
                return true
            } catch { print("⚠️ Could not save job.json: \(error)"); return false }
        }
        let new = PlanPlayer(heat: heat, room: safe, floorY: floorY, door: door, source: hot, saved: saved, onSave: keeps ? save : nil)
        new.machines = equipment; new.bare = bare
        return new
    }
    var onClose: (() -> Void)?
    /// Writes the room's plans (nil = none left); false = it couldn't. Not set = a finished room, nothing in it changes
    private let onSave: ((RetrievalFile?) -> Bool)?
    private var plans: SavedPlans
    private enum Check { case same, changed(Double, over: Bool), broken }    // a saved plan, played again in the room as it is now
    private var checks: [String: Check] = [:]
    private var machines: [EquipmentPlacement] = [], bare: RoomLayout?       // to say which machine is in the way
    private var needsThickWalls: Bool?                                      // true = with thin walls this plan breaks. nil = still being worked out
    private let heat: HeatMapGrid, room: RoomLayout
    private var settings = RouterSettings()
    private var plan: RetrievalPlan
    private var curies = PlanPlayer.curies { didSet { plan.sourceRateAt1m = curies * Self.ratePerCurie } }
    private var hasContainer = false, target = Target.container
    private var mine: (plan: RetrievalPlan, speed: Double, asked: WhatIf)?   // set = what plays is a "what if", and this is your own plan
    private var played: RetrievalPlan?                                      // the plan `run` belongs to
    private var takesTaps = false                                           // floor taps count only on the two cards that ask for one
    private var run: RetrievalRun?, fixes: [RetrievalFix]?                  // nil = still being worked out
    private var time = 0.0, playing = false, rate = 4.0, lastTick = 0.0, passedStop = false, showsBreak = false
    private var cheerLeft = 0.0, lookAt: (spot: SIMD2<Float>, until: Double)?
    private static let cheerSeconds = 1.5
    private let lesson: Lesson?                                             // set = Plan it yourself: the saved plan stays hidden until you compare
    private var tries = 0
    private var theirs: RetrievalRun?, theirsFails = false                  // the saved plan, played in this room. nil = still being worked out
    private var minesBack: (plan: RetrievalPlan, run: RetrievalRun)?        // set = the saved plan is on the floor, and this is yours
    private var working: Task<Void, Never>?                                 // stopped when a newer one starts, or by Cancel
    private static let searchSeconds = 5.0                                  // how long to look for a better spot around a tap
    private var job = 0                                                     // counts up, so an old answer that comes in late is ignored
    // What changes while it plays
    private let stepLabel = PlanCard.text("", .headline), clock = PlanCard.text("0:00"), slider = UISlider()
    private var doseLabels: [UILabel] = [], doseBars: [UIProgressView] = []
    private var playButton: UIButton?

    init(heat: HeatMapGrid, room: RoomLayout, floorY: Float, door: SIMD2<Float>, source: SIMD2<Float>, saved: RetrievalFile? = nil, lesson: Lesson? = nil,
         onSave: ((RetrievalFile?) -> Bool)? = nil) {
        self.heat = heat; self.room = room; self.lesson = lesson; self.onSave = onSave; plans = SavedPlans(lesson == nil ? saved : nil)
        settings.doseLimitMicroSv = 1000                                    // an example
        plan = RetrievalPlan(door: door, source: source, sourceRateAt1m: Self.curies * Self.ratePerCurie, container: source)
        if let saved {
            curies = saved.plan.sourceRateAt1m / Self.ratePerCurie
            plan = saved.plan
            settings.doseLimitMicroSv = saved.limit; settings.walkingSpeed = saved.walkingSpeed
        }
        if let lesson {
            curies = lesson.saved.plan.sourceRateAt1m / Self.ratePerCurie
            plan = lesson.start(door: door)
            settings.doseLimitMicroSv = lesson.saved.limit; settings.walkingSpeed = lesson.saved.walkingSpeed
        }
        stage = PlanStage(heat: heat, room: room, floorY: floorY)
        stage.place(plan, hasContainer: false)
        slider.minimumTrackTintColor = .white
        slider.accessibilityLabel = "Time"
        slider.addAction(UIAction { [weak self] _ in self?.scrub() }, for: .valueChanged)
        clock.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        if lesson != nil { brief(); playTheirs() } else if plans.all.isEmpty { askWhere() } else { list() }
    }

    // MARK: Before Play

    private var header: UIView {
        if let kept { return savedHeader(kept) }
        return PlanCard.header(lesson == nil ? "Get the source out" : "Your plan") { [weak self] in self?.onClose?() }
    }

    // MARK: Saved plans

    /// The saved plan that's open and not changed. nil = it's a new one, a "what if" or a lesson
    private var kept: RetrievalFile? {
        lesson == nil && mine == nil && hasContainer ? plans.match(plan, limit: settings.doseLimitMicroSv, speed: settings.walkingSpeed) : nil
    }

    private var allPlans: UIButton { PlanCard.button("All plans", "list.bullet") { [weak self] in self?.list() } }

    /// Every plan of this room: its name, and the most anyone gets. A second line only if there's something to know about it
    private func list(problem: String? = nil) {
        guard !plans.all.isEmpty else { startNew(); return }
        job += 1; working?.cancel()
        setPlaying(false); takesTaps = false; showsBreak = false
        mine = nil; run = nil; played = nil; time = 0; hasContainer = false
        stage.place(plan, hasContainer: false)
        var rows = [PlanCard.header("Saved plans") { [weak self] in self?.onClose?() }]
        if let problem { rows.append(PlanCard.text(problem, color: .systemOrange)) }
        rows.append(PlanCard.pair(PlanCard.text("Get the source out", .footnote, color: .lightGray), PlanCard.text("Highest dose, µSv", .footnote, color: .lightGray)))
        rows += plans.all.enumerated().map { row($1, isTeams: $0 == 0 && plans.all.count > 1) }
        if onSave != nil { rows.append(PlanCard.button("New plan", "plus", main: true) { [weak self] in self?.startNew() }) }
        card.fill(rows)
        if plans.all.contains(where: { checks[$0.id ?? ""] == nil }) { checkPlans() }
    }

    private func row(_ p: RetrievalFile, isTeams: Bool) -> UIView {
        var dose = sv(p.mostAnyone), over = p.isOver, notes: [String] = isTeams ? ["Team's plan"] : [], color = UIColor.lightGray
        switch checks[p.id ?? ""] {
        case .changed(let now, let isOver)?: dose = sv(now); over = isOver; notes.append("the room changed"); color = .systemOrange
        case .broken?: dose = "–"; over = false; notes.append("doesn't work in this room anymore"); color = .systemOrange
        default: break
        }
        if over { notes.append("over the limit"); color = .systemRed }
        let b = PlanCard.button(p.name ?? "Plan") { [weak self] in self?.show(p) }
        let note = notes.joined(separator: " · ")
        b.contentHorizontalAlignment = .leading
        b.configuration?.titleAlignment = .leading
        b.configuration?.contentInsets.trailing = 84                        // the dose stands there
        if !notes.isEmpty { b.configuration?.subtitle = note.prefix(1).uppercased() + note.dropFirst() }
        b.configuration?.subtitleTextAttributesTransformer = .init { var a = $0; a.font = .capped(.footnote); a.foregroundColor = color; return a }
        let n = PlanCard.text(dose, .headline, color: over ? .systemRed : .white)
        n.translatesAutoresizingMaskIntoConstraints = false
        n.isUserInteractionEnabled = false
        b.addSubview(n)
        NSLayoutConstraint.activate([n.trailingAnchor.constraint(equalTo: b.trailingAnchor, constant: -14), n.centerYAnchor.constraint(equalTo: b.centerYAnchor)])
        b.accessibilityValue = ["highest dose \(dose) microsieverts", note].filter { !$0.isEmpty }.joined(separator: ", ")
        return b
    }

    /// Plays every saved plan again in the room as it is now, so the list never shows an old number as if it still holds
    private func checkPlans() {
        let id = job, all = plans.all, heat = heat, room = room, base = settings
        Task.detached(priority: .userInitiated) { [weak self] in
            var found: [String: Check] = [:]
            for p in all {
                var s = base
                s.doseLimitMicroSv = p.limit; s.walkingSpeed = p.walkingSpeed
                if let x = try? RetrievalSimulator.run(p.plan, grid: RouteGrid(heat: heat, room: room, settings: s), room: room) {
                    found[p.id ?? ""] = p.differs(from: x) ? .changed(x.mostAnyone, over: x.problem != nil) : .same
                } else { found[p.id ?? ""] = .broken }
            }
            let done = found
            await MainActor.run {
                guard let self, id == self.job else { return }              // the list isn't on screen anymore
                self.checks = done
                if done.values.contains(where: { if case .same = $0 { return false } else { return true } }) { self.list() }
            }
        }
    }

    private func use(_ p: RetrievalFile) {
        curies = p.plan.sourceRateAt1m / Self.ratePerCurie
        settings.doseLimitMicroSv = p.limit; settings.walkingSpeed = p.walkingSpeed
        target = .container
    }

    private func show(_ p: RetrievalFile) {
        use(p)
        plan = p.plan; hasContainer = true
        work()
    }

    /// Another way to do the same job: the source, the way in and the limit stay, the choices are open again
    private func startNew() {
        if let first = plans.all.first { use(first); plan = Lesson(saved: first).start(door: first.plan.door) }
        hasContainer = false; run = nil; played = nil
        stage.place(plan, hasContainer: false)
        askWhere()
    }

    private func save(_ run: RetrievalRun, then: (String?) -> Void) {
        let new = RetrievalFile(plan: plan, limit: settings.doseLimitMicroSv, walkingSpeed: settings.walkingSpeed, people: run.people.count,
                                highestDose: run.highestDose, saved: ISO8601DateFormatter().string(from: Date()), most: run.mostAnyone)
        let old = kept
        let worked = change { if let old { $0.update(old.id, new) } else { $0.add(new) } }
        if worked, let id = kept?.id { checks[id] = .same }
        then(worked ? nil : "It couldn't be saved. Try again.")
    }

    /// Changes the list and writes it. If it can't be written, the list stays as it was
    private func change(_ how: (inout SavedPlans) -> Void) -> Bool {
        var new = plans
        how(&new)
        guard onSave?(new.file) == true else { return false }
        plans = new
        return true
    }

    private func savedHeader(_ p: RetrievalFile) -> UIView {
        let row = UIStackView(arrangedSubviews: [PlanCard.text(p.name ?? "Plan", .headline)])
        row.alignment = .center
        if onSave != nil {
            let more = PlanCard.symbol("ellipsis.circle", "Plan menu") { }
            var items = [UIAction(title: "Rename", image: UIImage(systemName: "pencil")) { [weak self] _ in self?.rename(p) }]
            if plans.all.first?.id != p.id, !p.isOver {
                items.append(UIAction(title: "Make it the team's plan", image: UIImage(systemName: "checkmark.seal")) { [weak self] _ in
                    guard let self else { return }
                    let worked = self.change { $0.makeTeams(p.id) }
                    self.list(problem: worked ? nil : "It couldn't be saved. Try again.")
                })
            }
            items.append(UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.delete(p) })
            more.menu = UIMenu(children: items)
            more.showsMenuAsPrimaryAction = true
            row.addArrangedSubview(more)
        }
        row.addArrangedSubview(PlanCard.symbol("xmark", "Close") { [weak self] in self?.onClose?() })
        return row
    }

    private func rename(_ p: RetrievalFile) {
        let alert = UIAlertController(title: "Rename plan", message: nil, preferredStyle: .alert)
        alert.addTextField { $0.text = p.name; $0.clearButtonMode = .always; $0.autocapitalizationType = .sentences }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Rename", style: .default) { [weak self, weak alert] _ in
            guard let self else { return }
            let worked = self.change { $0.rename(p.id, alert?.textFields?.first?.text ?? "") }
            self.list(problem: worked ? nil : "It couldn't be saved. Try again.")
        })
        present(alert)
    }

    private func delete(_ p: RetrievalFile) {
        let alert = UIAlertController(title: "Delete \"\(p.name ?? "this plan")\"?", message: "This can't be undone. Finished versions of this room keep their own copy.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Delete", style: .destructive) { [weak self] _ in
            guard let self else { return }
            let worked = self.change { $0.remove(p.id) }
            self.list(problem: worked ? nil : "It couldn't be deleted. Try again.")
        })
        present(alert)
    }

    /// From whichever screen the card is on
    private func present(_ alert: UIAlertController) {
        var next: UIResponder? = card
        while let r = next, !(r is UIViewController) { next = r.next }
        (next as? UIViewController)?.present(alert, animated: true)
    }

    private func askWhere(problem: String? = nil) {
        playing = false; takesTaps = true
        var rows = [header]
        let ask = ["Where does the lead container go?", "Where is the source?", "Where do people come in?", "Where do the others wait?"][target.rawValue]
        rows.append(PlanCard.text(ask, .title3, bold: true))
        rows.append(PlanCard.text(problem ?? "Tap the floor.", color: problem == nil ? .lightGray : .systemOrange))
        rows.append(targets())
        if hasContainer { rows.append(PlanCard.button(numbersTitle) { [weak self] in self?.numbers() }) }
        if !plans.all.isEmpty { rows.append(allPlans) }
        card.fill(rows)
    }

    private func targets() -> UIView {
        // In a lesson the source is a fact of the job, not a choice
        let all: [(Target, String)] = [(.container, "Container")] + (lesson == nil ? [(.source, "Source")] : []) + [(.door, "Way in")] + (plan.crew > 1 ? [(.waiting, "Waiting")] : [])
        let s = UISegmentedControl(items: all.map(\.1))
        s.selectedSegmentIndex = all.firstIndex { $0.0 == target } ?? 0
        s.addAction(UIAction { [weak self, weak s] _ in
            guard let self, let s, all.indices.contains(s.selectedSegmentIndex) else { return }
            self.target = all[s.selectedSegmentIndex].0
            if self.hasContainer, self.run != nil { self.ready() } else { self.askWhere() }
        }, for: .valueChanged)
        s.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        return s
    }

    /// Who gets the most from waiting (walking to the spot included), and how much of their dose that is
    private func waitingPart(_ run: RetrievalRun) -> (who: Int, dose: Double, total: Double)? {
        guard run.people.count > 1 else { return nil }
        return run.people.map { ($0.number, ($0.doseByStep[.waiting] ?? 0) + ($0.doseByStep[.gathering] ?? 0), $0.totalDose) }.max { $0.1 < $1.1 }
    }

    /// `note` = what came of "Suggest a spot"
    private func ready(note: String? = nil) {
        playing = false; takesTaps = true
        showsBreak = false
        let people = plan.crew == 1 ? "1 person" : "Up to \(plan.crew) people"
        var rows = [header]
        let kept = kept, changed = run.map { kept?.differs(from: $0) == true } ?? false
        if changed { rows.append(PlanCard.text("The room changed since this was saved, so the numbers are new. Play it again.", .footnote, color: .systemOrange)) }
        if let mine {                                                       // never mistaken for your own plan
            rows.append(PlanCard.text("What if: \(mine.asked.words(mine.plan).lowercasedFirst)?", bold: true, color: .systemOrange))
            rows += [PlanCard.button("Play it", "play.fill", main: true) { [weak self] in self?.play(from: 0) },
                     PlanCard.button("Back to your plan") { [weak self] in self?.backToMine() }]
            takesTaps = false
            card.fill(rows)
            return
        }
        rows += [  targets(),
                   PlanCard.text(target == .waiting ? "Tap the floor to choose where they wait for their turn." : "Tap the floor to move the \(["container", "source", "way in"][target.rawValue]).", .footnote, color: .lightGray)]
        if target == .waiting {
            if let run, let w = waitingPart(run) { rows.append(PlanCard.text("Person \(w.who) gets \(sv(w.dose)) of their \(sv(w.total)) µSv from waiting.")) }
            else if run?.problem != nil { rows.append(PlanCard.text("Too hot to wait there: a second person doesn't help.", color: .systemOrange)) }
            else { rows.append(PlanCard.text("One person can do this job, so nobody waits.")) }
            if let note { rows.append(PlanCard.text(note, .footnote, color: .systemOrange)) }
            var spots = lesson != nil ? [] : [PlanCard.button("Suggest a spot", "wand.and.stars") { [weak self] in self?.suggestWaiting() }]
            if plan.waitingSpot != nil { spots.append(PlanCard.button("At the way in") { [weak self] in self?.plan.waitingSpot = nil; self?.work() }) }
            if !spots.isEmpty, run.map({ $0.people.count > 1 || $0.problem != nil }) == true { rows.append(PlanCard.side(spots)) }
        }
        rows += [  PlanCard.button("Play the plan", "play.fill", main: true) { [weak self] in self?.play(from: 0) }]
        if let run, lesson == nil {
            var more = [PlanCard.button("What if…", "questionmark.circle") { [weak self] in self?.whatIfs() }]
            if onSave != nil, kept == nil || changed {
                more.append(PlanCard.button(kept == nil ? "Save plan" : "Update", "square.and.arrow.down") { [weak self] in self?.save(run) { self?.ready(note: $0) } })
            } else if !plans.all.isEmpty { more.append(allPlans) }
            rows.append(PlanCard.side(more))
            if target != .waiting, let note { rows.append(PlanCard.text(note, .footnote, color: .systemOrange)) }
        }
        rows += [  PlanCard.more("\(people), limit \(sv(settings.doseLimitMicroSv)) µSv", [
                       PlanCard.pair(PlanCard.text("Made-up source", .footnote, color: .lightGray), PlanCard.text("\(String(format: "%.0f", plan.sourceRateAt1m / Self.ratePerCurie)) Ci Cs-137", .footnote)),
                       PlanCard.pair(PlanCard.text("Pole", .footnote, color: .lightGray), PlanCard.text("\(String(format: "%g", plan.poleLength)) m", .footnote)),
                       PlanCard.pair(PlanCard.text("Limit, an example", .footnote, color: .lightGray), PlanCard.text(DoseWords.limit(settings.doseLimitMicroSv), .footnote)),
                       PlanCard.key(),
                       PlanCard.button("Change numbers") { [weak self] in self?.numbers() }].dropLast(lesson == nil ? 0 : 1))]
        if lesson != nil { rows.insert(PlanCard.button(numbersTitle, "person.2") { [weak self] in self?.numbers() }, at: rows.count - 2) }
        card.fill(rows)
    }

    // MARK: Plan it yourself (Lesson.swift)

    private var numbersTitle: String { lesson == nil ? "Change numbers" : "People and pole" }

    private func brief() {
        takesTaps = false
        card.fill([header,
                   PlanCard.text("I'm your trainer. Get this source into a lead container. Nobody may get more than \(sv(settings.doseLimitMicroSv)) µSv.", .title3, bold: true),
                   PlanCard.text("You decide where the container goes, the way in, how many people, and the pole. Then we'll look at the saved plan."),
                   PlanCard.button("Start planning", main: true) { [weak self] in self?.askWhere() },
                   PlanCard.text("SIMULATED practice with a made-up source. Not a qualification.", .footnote, color: .lightGray)])
    }

    /// The saved plan goes through the engine again, in the room as it is now, so both plans are judged the same way
    private func playTheirs() {
        guard let p = lesson?.saved.plan else { return }
        let heat = heat, room = room, settings = settings
        Task.detached(priority: .userInitiated) { [weak self] in
            let run = try? RetrievalSimulator.run(p, grid: RouteGrid(heat: heat, room: room, settings: settings), room: room)
            await MainActor.run {
                guard let self else { return }
                if let run, run.problem == nil { self.theirs = run } else { self.theirsFails = true }
            }
        }
    }

    /// Your plan next to the saved one
    private func compare() {
        if let back = minesBack {                                           // you just watched the saved one: yours goes back on the floor
            minesBack = nil
            plan = back.plan; run = back.run; played = back.plan
            stage.load(back.run, back.plan, speed: settings.walkingSpeed)
        }
        guard let lesson, let now = run else { return }
        setPlaying(false); takesTaps = false; showsBreak = false; time = 0; passedStop = false
        stage.show(0)
        let change = PlanCard.button("Change my plan") { [weak self] in self?.ready() }
        guard let then = theirs else {
            card.fill([PlanCard.header("Your plan and theirs") { [weak self] in self?.onClose?() },
                       PlanCard.text(theirsFails ? "The saved plan doesn't work in this room anymore, so there's nothing to compare with." : "Still working out the saved plan. Try again in a moment.", color: .systemOrange),
                       change])
            return
        }
        func cell(_ s: String, _ color: UIColor = .white, _ style: UIFont.TextStyle = .headline) -> UILabel { let l = PlanCard.text(s, style, color: color); l.textAlignment = .right; return l }
        func line(_ name: String, _ mine: String, _ saved: String, alarm: Bool = false) -> UIView {
            let row = UIStackView(arrangedSubviews: [PlanCard.text(name, .footnote, color: .lightGray), cell(mine, alarm ? .systemRed : .white), cell(saved)])
            row.distribution = .fillEqually
            row.isAccessibilityElement = true
            row.accessibilityLabel = "\(name): yours \(mine), saved plan \(saved)"
            return row
        }
        let top = UIStackView(arrangedSubviews: [PlanCard.text("Dose in µSv", .footnote, color: .lightGray), cell("Yours", .lightGray, .footnote), cell("Saved", .lightGray, .footnote)])
        top.distribution = .fillEqually
        let why = PlanCard.text("Finding what made the difference…", color: .lightGray)
        let theirPlan = lesson.saved.plan, myPlan = plan
        func minutes(_ r: RetrievalRun) -> String { String(format: "%d:%02d", Int(r.duration) / 60, Int(r.duration) % 60) }
        card.fill([PlanCard.header("Your plan and theirs") { [weak self] in self?.onClose?() },
                   PlanCard.text(Lesson.verdict(mine: now, theirs: then), bold: true, color: now.problem != nil ? .systemOrange : .white), top,
                   line("Highest", sv(now.mostAnyone), sv(then.mostAnyone), alarm: now.problem != nil),
                   line("Everyone together", sv(now.totalDose), sv(then.totalDose)),
                   line("People carrying", "\(now.people.count)", "\(then.people.count)"),
                   why,
                   PlanCard.button("Watch the saved plan", "play.fill", main: true) { [weak self] in self?.watchTheirs() },
                   PlanCard.side([change, PlanCard.button("Done") { [weak self] in self?.onClose?() }]),
                   PlanCard.more("\(tries == 1 ? "First try" : "Try \(tries)") · SIMULATED", [
                       line("Carried", String(format: "%.1f m", now.carryMeters), String(format: "%.1f m", then.carryMeters)),
                       line("Pole", String(format: "%g m", myPlan.poleLength), String(format: "%g m", theirPlan.poleLength)),
                       line("Time", minutes(now), minutes(then)),
                       PlanCard.text("The saved plan is one good answer, not the only one.", .footnote, color: .lightGray)])])
        job += 1
        let id = job, heat = heat, room = room, settings = settings
        Task.detached(priority: .userInitiated) { [weak self, weak why] in
            let grid = RouteGrid(heat: heat, room: room, settings: settings)
            let found = Lesson.biggestDifference(mine: (myPlan, now), theirs: (theirPlan, then)) { try RetrievalSimulator.run($0, grid: grid, room: room) }
            await MainActor.run {
                guard let self, id == self.job, let why else { return }
                why.textColor = .white
                if let d = found {
                    why.text = "What mattered most: \(d.choice.words). With \(d.mineIsBetter ? "your" : "their") choice, the \(d.mineIsBetter ? "saved plan's" : "") highest dose \(d.mineIsBetter ? "" : "in your plan ")goes from \(sv(d.before)) to \(sv(d.after)) µSv.".replacingOccurrences(of: "  ", with: " ").unbrokenUnits
                } else { why.isHidden = Lesson.same(now.mostAnyone, then.mostAnyone); why.text = "No single choice explains the difference." }
            }
        }
    }

    private func watchTheirs() {
        guard let lesson, let now = run, let then = theirs else { return }
        minesBack = (plan, now)
        plan = lesson.saved.plan; run = then; played = plan
        stage.load(then, plan, speed: settings.walkingSpeed)
        play(from: 0)
    }

    // MARK: What if

    private func whatIfs() {
        takesTaps = false
        var rows: [UIView] = [PlanCard.header("What if…") { [weak self] in self?.ready() }]
        for q in WhatIf.allCases where q.change(plan, speed: settings.walkingSpeed, people: run?.people.count) != nil {
            let b = PlanCard.button(q.words(plan)) { [weak self] in self?.ask(q) }
            b.contentHorizontalAlignment = .leading
            rows.append(b)
        }
        card.fill(rows)
    }

    /// Works it out next to your own plan. Yours doesn't change
    private func ask(_ q: WhatIf) {
        guard let now = run, let (p, speed) = q.change(plan, speed: settings.walkingSpeed, people: run?.people.count) else { return }
        job += 1
        card.fill([PlanCard.header("What if…") { [weak self] in self?.job += 1; self?.whatIfs() }, PlanCard.text("Working it out…", color: .lightGray)])
        let id = job, heat = heat, room = room
        var changed = settings; changed.walkingSpeed = speed
        let settings = changed
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = Result { try RetrievalSimulator.run(p, grid: RouteGrid(heat: heat, room: room, settings: settings), room: room) }
            await MainActor.run { if let self, id == self.job { self.compare(q, now, result, p, speed) } }
        }
    }

    private func compare(_ q: WhatIf, _ now: RetrievalRun, _ result: Result<RetrievalRun, Error>, _ p: RetrievalPlan, _ speed: Double) {
        var rows: [UIView] = [PlanCard.header("What if: \(q.words(plan).lowercasedFirst)?") { [weak self] in self?.ready() }]
        guard case .success(let then) = result else {
            var why = "The app can't work this out."
            if case .failure(let e) = result, let e = e as? RetrievalError { why = e.rawValue }
            card.fill(rows + [PlanCard.text(why, color: .systemOrange), PlanCard.button("Ask more") { [weak self] in self?.whatIfs() }])
            return
        }
        func line(_ name: String, _ value: (RetrievalRun) -> String, alarm: Bool = false) -> UIView {
            func cell(_ s: String, _ color: UIColor = .white, _ style: UIFont.TextStyle = .headline) -> UILabel { let l = PlanCard.text(s, style, color: color); l.textAlignment = .right; return l }
            let row = UIStackView(arrangedSubviews: [PlanCard.text(name, .footnote, color: .lightGray), cell(value(now), alarm && now.problem != nil ? .systemRed : .white), cell(value(then), alarm && then.problem != nil ? .systemRed : .white)])
            row.distribution = .fillEqually
            row.isAccessibilityElement = true
            row.accessibilityLabel = "\(name): now \(value(now)), then \(value(then))"
            return row
        }
        let top = UIStackView(arrangedSubviews: ["Dose in µSv", "Your plan", "What if"].enumerated().map { let l = PlanCard.text($1, .footnote, color: .lightGray); l.textAlignment = $0 == 0 ? .left : .right; return l })
        top.distribution = .fillEqually
        rows += [PlanCard.text(WhatIf.verdict(now, then), bold: true, color: then.problem != nil ? .systemOrange : .white), top,
                 line("Highest (limit \(sv(now.limit)))", { sv($0.mostAnyone) }, alarm: true), line("Total, incl. placing", { sv($0.totalDose) }), line("People carrying", { "\($0.people.count)" }),
                 PlanCard.button("Watch it", "play.fill", main: true) { [weak self] in
                     guard let self else { return }
                     self.mine = (self.plan, self.settings.walkingSpeed, q)
                     self.take(p, speed); self.work(thenPlay: true)
                 }]
        var last = [PlanCard.button("Ask more") { [weak self] in self?.whatIfs() }]
        if q.isChoice { last.append(PlanCard.button("Change my plan") { [weak self] in self?.take(p, speed); self?.work() }) }
        rows.append(PlanCard.side(last))
        card.fill(rows)
    }

    private func take(_ p: RetrievalPlan, _ speed: Double) {
        curies = p.sourceRateAt1m / Self.ratePerCurie                       // so Change numbers shows the same source
        plan = p; settings.walkingSpeed = speed
    }

    private func backToMine() {
        guard let mine else { return }
        self.mine = nil
        take(mine.plan, mine.speed)
        work()
    }

    /// A tap on the floor of the model
    func tapped(_ spot: SIMD2<Float>?) {
        guard takesTaps, let spot else { return }
        guard isScanned(near: spot) else { askWhere(problem: "That's outside the scanned room. Tap the floor inside it."); return }
        let before = (plan, hasContainer)
        lookAt = (spot, CACurrentMediaTime() + 1.6)
        switch target {
        case .container: plan.container = spot; hasContainer = true
        case .source: plan.source = spot
        case .door: plan.door = spot
        case .waiting: plan.waitingSpot = spot
        }
        work(near: target == .container, before: before)
    }

    /// Scanned floor within reach of a tap
    private func isScanned(near p: SIMD2<Float>) -> Bool {
        let c = Int(((p.x - heat.originX) / heat.resolution).rounded(.down)), r = Int(((p.y - heat.originZ) / heat.resolution).rounded(.down)), reach = 4
        return (-reach...reach).contains { dz in (-reach...reach).contains { dx in
            let x = c + dx, z = r + dz
            return x >= 0 && x < heat.width && z >= 0 && z < heat.height && heat.inside[z * heat.width + x]
        } }
    }

    /// Which placed machine is it? The first one without which the same plan can be done
    private nonisolated static func inTheWay(_ p: RetrievalPlan, _ why: RetrievalError?, machines: [EquipmentPlacement], bare: RoomLayout?, heat: HeatMapGrid, settings: RouterSettings) -> String? {
        guard let bare, let why, why != .containerSpotTooHot else { return nil }
        func works(_ left: [EquipmentPlacement]) -> Bool {
            let room = bare.avoiding(left)
            do { _ = try RetrievalSimulator.run(p, grid: RouteGrid(heat: heat, room: room, settings: settings), room: room); return true }
            catch { return (error as? RetrievalError) == .containerSpotTooHot }       // it fits; that it's too hot is another matter
        }
        for m in machines where works(machines.filter { $0.id != m.id }) { return "The \(m.name) is in the way. Tap another spot, or close this and move it." }
        return machines.count > 1 && works([]) ? "The placed equipment is in the way. Tap another spot, or close this and move it." : nil
    }

    /// Looks for a waiting spot that lowers the highest dose
    private func suggestWaiting() {
        job += 1
        takesTaps = false
        card.fill([header, PlanCard.text("Looking for a better spot…", color: .lightGray)])
        let id = job, now = plan, heat = heat, room = room, settings = settings
        Task.detached(priority: .userInitiated) { [weak self] in
            let better = RetrievalSimulator.betterWaitingSpot(now, grid: RouteGrid(heat: heat, room: room, settings: settings), room: room)
            await MainActor.run {
                guard let self, id == self.job else { return }
                if let better { self.plan = better; self.work() } else { self.ready(note: "No spot found that clearly lowers the highest dose.") }
            }
        }
    }

    /// Plays the plan through the engine, away from the main thread. A container spot that doesn't fit moves to the closest one that does
    private func work(near: Bool = false, before: (RetrievalPlan, Bool)? = nil, thenPlay: Bool = false) {
        guard hasContainer else { target = .container; stage.place(plan, hasContainer: false); askWhere(); return }
        if plan.crew == 1, target == .waiting { target = .container }
        job += 1
        setPlaying(false); takesTaps = false; time = 0
        stage.place(plan, hasContainer: true)                               // you see your tap at once
        card.fill([header, PlanCard.text("Working it out…", color: .lightGray),
                   PlanCard.button("Cancel") { [weak self] in
                       guard let self else { return }
                       self.working?.cancel()
                       self.worked(self.job, nil, "Stopped. Tap the floor to try again.", before, false)
                       self.job += 1                                        // an answer that still comes in is ignored
                   }])
        needsThickWalls = nil
        working?.cancel()
        let id = job, wanted = plan, heat = heat, room = room, settings = settings, machines = machines, bare = bare, practicing = lesson != nil
        working = Task.detached(priority: .userInitiated) { [weak self] in
            let grid = RouteGrid(heat: heat, room: room, settings: settings)
            var spots = [wanted.container]
            if near {
                let all = (0..<(heat.width * heat.height)).filter { heat.inside[$0] }.map { heat.cellCenter(col: $0 % heat.width, row: $0 / heat.width) }
                spots += all.filter { simd_distance($0, wanted.container) < 0.8 }.sorted { simd_distance($0, wanted.container) < simd_distance($1, wanted.container) }
            }
            var found: (RetrievalPlan, RetrievalRun)?, problem: RetrievalError?
            let started = Date()
            for spot in spots {
                if Task.isCancelled || Date().timeIntervalSince(started) > Self.searchSeconds { break }
                var p = wanted; p.container = spot
                do { found = (p, try RetrievalSimulator.run(p, grid: grid, room: room)); break } catch {
                    problem = problem ?? error as? RetrievalError
                    // In a training, too close is an answer: moving the container for them would be making the plan for them
                    if practicing, error as? RetrievalError == .containerSpotTooHot { break }
                }
            }
            if Task.isCancelled { return }
            let result = found, why = problem
            let words = result == nil ? Self.inTheWay(wanted, why, machines: machines, bare: bare, heat: heat, settings: settings) ?? why?.rawValue : nil
            await MainActor.run { self?.worked(id, result, words, before, thenPlay) }
            // Does it only hold because the walls are assumed to be concrete?
            if let (p, x) = result, x.problem == nil, p.thinWalls != true {
                var thin = p; thin.thinWalls = true
                let breaks = (try? RetrievalSimulator.run(thin, grid: grid, room: room)).map { $0.problem != nil } ?? true
                await MainActor.run { if let self, id == self.job { self.needsThickWalls = breaks } }
            }
            // The fixes take longer (many plans played through), so they come in while you're already watching
            guard !practicing, let (p, x) = result, x.problem != nil else { return }
            let fixes = RetrievalSimulator.fixes(p, grid: grid, room: room)
            await MainActor.run { self?.gotFixes(id, fixes) }
        }
    }

    private func worked(_ id: Int, _ found: (RetrievalPlan, RetrievalRun)?, _ why: String?, _ before: (RetrievalPlan, Bool)?, _ thenPlay: Bool) {
        guard id == job else { return }
        guard let (p, r) = found else {
            if let before {                                                 // that tap didn't work: everything stays where it was
                (plan, hasContainer) = before
                if let run, let played { plan = played; stage.load(run, played, speed: settings.walkingSpeed) } else { stage.place(plan, hasContainer: hasContainer) }
            } else { run = nil; played = nil; stage.place(plan, hasContainer: hasContainer) }      // these numbers don't work here: change them, or tap another spot
            askWhere(problem: why)
            return
        }
        plan = p; played = p; run = r; fixes = nil; time = 0; passedStop = false
        stage.load(r, p, speed: settings.walkingSpeed)
        if thenPlay { play(from: 0) } else { ready() }
    }

    private func gotFixes(_ id: Int, _ new: [RetrievalFix]) {
        guard id == job else { return }
        fixes = new
        if showsBreak, let run, let problem = run.problem { broke(problem, run) }
    }

    // MARK: Change numbers

    private func numbers() {
        takesTaps = false
        var rows: [UIView] = [PlanCard.header(numbersTitle) { [weak self] in self?.work() }]
        func slide(_ name: String, _ value: Double, _ range: ClosedRange<Double>, _ step: Double, _ show: @escaping (Double) -> String, _ set: @escaping (PlanPlayer, Double) -> Void) {
            let label = PlanCard.text(show(value)), s = UISlider()
            s.minimumValue = Float(range.lowerBound); s.maximumValue = Float(range.upperBound); s.value = Float(value)
            s.minimumTrackTintColor = RouteLayer.routeColor
            s.accessibilityLabel = name
            s.addAction(UIAction { [weak self, weak s, weak label] _ in
                guard let self, let s else { return }
                let v = (Double(s.value) / step).rounded() * step
                label?.text = show(v); s.accessibilityValue = show(v); set(self, v)
            }, for: .valueChanged)
            let title = PlanCard.text(name, .footnote)
            title.widthAnchor.constraint(equalToConstant: 96).isActive = true
            label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
            label.textAlignment = .right
            label.widthAnchor.constraint(equalToConstant: 74).isActive = true
            let row = UIStackView(arrangedSubviews: [title, s, label])
            row.spacing = 10; row.alignment = .center
            rows.append(row)
        }
        slide("People", Double(plan.crew), 1...4, 1, { String(format: "%.0f", $0) }) { $0.plan.crew = Int($1); $0.plan.useEveryone = nil }
        slide("Pole", Double(plan.poleLength), 1...4, 0.5, { String(format: "%.1f m", $0) }) { $0.plan.poleLength = Float($1) }
        if lesson != nil {                                                  // the rest are facts of the job
            rows.append(PlanCard.text("The app uses the fewest people who stay under the limit. More people share the dose, but together they get more. A longer pole keeps you farther away, but has to fit around corners.", .footnote, color: .lightGray))
            rows.append(PlanCard.button("Done", main: true) { [weak self] in self?.work() })
            card.fill(rows)
            return
        }
        slide("Limit, each", settings.doseLimitMicroSv, 500...10_000, 500, { "\(sv($0)) µSv" }) { $0.settings.doseLimitMicroSv = $1 }
        slide("Source", curies, 10...300, 10, { String(format: "%.0f Ci", $0) }) { $0.curies = $1 }
        slide("Walking", settings.walkingSpeed, 0.3...1.5, 0.1, { String(format: "%.1f m/s", $0) }) { $0.settings.walkingSpeed = $1 }
        slide("Picking it up", plan.pickUpSeconds, 5...60, 5, { String(format: "%.0f s", $0) }) { $0.plan.pickUpSeconds = $1 }
        slide("Putting it in", plan.putAwaySeconds, 5...60, 5, { String(format: "%.0f s", $0) }) { $0.plan.putAwaySeconds = $1 }
        rows.append(PlanCard.text("Example numbers and estimates, SIMULATED.", .caption1, color: .lightGray))
        rows.append(PlanCard.button("Done", main: true) { [weak self] in self?.work() })
        card.fill(rows)
    }

    // MARK: Playing

    /// `past` = keep watching after the moment it broke
    private func play(from t: Double, past: Bool = false) {
        guard let run else { return }
        takesTaps = false
        time = t
        showsBreak = false
        if t == 0 { passedStop = past; if minesBack == nil { tries += 1 } }
        cheerLeft = t == 0 && !past && !UIAccessibility.isReduceMotionEnabled ? Self.cheerSeconds : 0
        slider.maximumValue = Float(run.duration)
        doseLabels = run.people.map { _ in let l = PlanCard.text(""); l.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium); return l }
        doseBars = run.people.map { _ in let b = UIProgressView(progressViewStyle: .bar); b.trackTintColor = UIColor.white.withAlphaComponent(0.18)
            b.heightAnchor.constraint(equalToConstant: 8).isActive = true; b.layer.cornerRadius = 4; b.clipsToBounds = true; return b }
        var rows: [UIView] = []
        let top = UIStackView(arrangedSubviews: [stepLabel, PlanCard.symbol("xmark", "Stop") { [weak self] in self?.stopPlaying() }])
        top.alignment = .center
        rows.append(top)
        for (k, p) in run.people.enumerated() {
            let who = PlanCard.text(""), name = NSMutableAttributedString(string: "●  ", attributes: [.foregroundColor: PlanStage.stripes[(p.number - 1) % 4]])
            name.append(NSAttributedString(string: run.people.count == 1 ? "Their dose" : "Person \(p.number)"))
            who.attributedText = name                                       // the dot is the color they have in the room
            rows.append(PlanCard.pair(who, doseLabels[k]))
            rows.append(doseBars[k])
        }
        let toggle = PlanCard.symbol("pause.fill", "Pause") { [weak self] in self?.togglePlay() }
        toggle.configuration?.background.backgroundColor = RouteLayer.routeColor
        toggle.configuration?.background.cornerRadius = 22
        playButton = toggle
        let faster = PlanCard.button("\(Int(rate))x") { }
        faster.accessibilityLabel = "Speed"
        faster.addAction(UIAction { [weak self, weak faster] _ in
            guard let self else { return }
            self.rate = self.rate == 1 ? 4 : self.rate == 4 ? 8 : 1
            faster?.configuration?.title = "\(Int(self.rate))x"
        }, for: .touchUpInside)
        faster.widthAnchor.constraint(equalToConstant: 64).isActive = true
        clock.widthAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        let controls = UIStackView(arrangedSubviews: [toggle, slider, clock, faster])
        controls.spacing = 10; controls.alignment = .center
        rows.append(controls)
        card.fill(rows)
        setPlaying(true)
        show()
        if cheerLeft > 0 { stepLabel.text = "Ready!" }
    }

    private func setPlaying(_ on: Bool) {
        playing = on
        lastTick = CACurrentMediaTime()
        playButton?.configuration?.image = UIImage(systemName: on ? "pause.fill" : "play.fill")
        playButton?.accessibilityLabel = on ? "Pause" : "Play"
    }

    private func togglePlay() { setPlaying(!playing) }

    private func stopPlaying() {
        time = 0; passedStop = false
        setPlaying(false)
        stage.show(0)
        if minesBack != nil { compare() } else { ready() }
    }

    private func scrub() {
        guard let run else { return }
        setPlaying(false)
        time = Double(slider.value)
        cheerLeft = 0
        if let stop = run.problem?.time { passedStop = time >= stop }        // they looked past it themselves
        show()
    }

    /// Every frame. `eye` = where the camera is, in the world
    func tick(eye: SIMD3<Float>) {
        let now = CACurrentMediaTime(), passed = min(now - lastTick, 0.1)
        lastTick = now
        guard playing, let run else {
            if time == 0 { stage.wait(eye: eye, spot: lookAt.flatMap { now < $0.until ? $0.spot : nil }) }
            return
        }
        if cheerLeft > 0 {                                                  // "Ready!" first, then the clock starts
            cheerLeft -= passed
            stage.wait(eye: eye, spot: nil, cheer: Float(1 - max(cheerLeft, 0) / Self.cheerSeconds))
            return
        }
        time += passed * rate
        if let problem = run.problem, !passedStop, time >= problem.time {
            time = problem.time; passedStop = true
            show(); setPlaying(false); broke(problem, run)
            return
        }
        if time >= run.duration { time = run.duration; show(); setPlaying(false); finished(run); return }
        show()
    }

    private func show() {
        guard let run else { return }
        stage.show(time)
        slider.value = Float(time)
        clock.text = String(format: "%d:%02d", Int(time) / 60, Int(time) % 60)
        let states = run.people.map { $0.now(time) }
        if let busy = states.first(where: { ![.waiting, .out].contains($0.step) }) ?? states.last { stepLabel.text = busy.step.inWords.prefix(1).uppercased() + busy.step.inWords.dropFirst() }
        for (k, s) in states.enumerated() {
            let part = s.dose / run.limit
            doseLabels[k].text = "\(sv(s.dose)) of \(sv(run.limit)) µSv"
            doseBars[k].progress = Float(min(part, 1))
            doseBars[k].progressTintColor = part > 1.0001 ? .systemRed : part > 0.5 ? .systemOrange : .systemYellow
        }
    }

    // MARK: How it ends

    private func broke(_ problem: RetrievalProblem, _ run: RetrievalRun) {
        showsBreak = true
        var why = "They would go over \(DoseWords.limit(run.limit)) while \(problem.overStep.inWords)"
        if let left = problem.metersLeftToCarry { why += ", \(String(format: "%.0f", max(left, 1))) m from the container" }
        var rows = [PlanCard.header("This plan breaks", color: .systemRed) { [weak self] in self?.onClose?() },
                    PlanCard.text(why + ". " + (problem.time > 0 && problem.shareOfLimit > 0 ? "This is the last moment to turn back." : "Don't go in."))]
        if lesson != nil {                                                  // no ready-made fixes here: finding one is the lesson
            rows.append(PlanCard.text("What can you change: the distance, the pole, or who does what?", bold: true))
            rows += [PlanCard.button("Change my plan", main: true) { [weak self] in self?.stopPlaying() },
                     PlanCard.side([PlanCard.button("Keep watching") { [weak self] in guard let self else { return }; self.play(from: self.time, past: true) },
                                    PlanCard.button("See saved plan") { [weak self] in self?.compare() }])]
            card.fill(rows, alarm: true)
            return
        }
        let fixes = fixes ?? []
        if mine != nil { rows.append(PlanCard.button("Back to your plan") { [weak self] in self?.backToMine() }) }     // fixes are for your own plan
        else if self.fixes == nil { rows.append(PlanCard.text("Looking for a fix…", color: .lightGray)) }
        else if fixes.isEmpty { rows.append(PlanCard.text("No single change tried here is enough.", color: .lightGray)) }
        else {
            rows.append(PlanCard.pair(PlanCard.text("Try a fix", .footnote, color: .lightGray), PlanCard.text("Highest dose, µSv", .footnote, color: .lightGray)))
            for fix in fixes.prefix(3) {
                let b = PlanCard.button(fix.title + (fix.plan.crew > plan.crew ? " (together \(sv(fix.totalDose)))" : "")) { [weak self] in self?.use(fix) }
                b.contentHorizontalAlignment = .leading
                let n = PlanCard.text(sv(fix.highestDose), .headline)
                n.translatesAutoresizingMaskIntoConstraints = false
                n.isUserInteractionEnabled = false
                b.addSubview(n)
                NSLayoutConstraint.activate([n.trailingAnchor.constraint(equalTo: b.trailingAnchor, constant: -14), n.centerYAnchor.constraint(equalTo: b.centerYAnchor)])
                b.accessibilityValue = "highest dose \(sv(fix.highestDose)) microsieverts"
                rows.append(b)
            }
        }
        rows.append(PlanCard.side([PlanCard.button("Keep watching", "play.fill") { [weak self] in guard let self else { return }; self.play(from: self.time, past: true) },
                                   PlanCard.button("Change") { [weak self] in self?.stopPlaying() }]))
        card.fill(rows, alarm: true)
    }

    private func use(_ fix: RetrievalFix) {
        plan = fix.plan
        showsBreak = false
        work(thenPlay: true)
    }

    private func finished(_ run: RetrievalRun, problem: String? = nil) {
        if minesBack != nil { compare(); return }
        let over = run.problem != nil
        var rows = [PlanCard.header(over ? "Over the limit" : "Under the limit in this simulation", color: over ? .systemRed : .white) { [weak self] in self?.onClose?() },
                    PlanCard.pair(PlanCard.text(run.placingDose > run.highestDose ? "Most: placing the container" : run.people.count == 1 ? "Most: carrying the source" : "Most: person \(run.people.max { $0.totalDose < $1.totalDose }?.number ?? 1)"),
                                  PlanCard.text("\(sv(run.mostAnyone)) of \(sv(run.limit)) µSv"))]
        rows.append(PlanCard.text("Limit \(DoseWords.limit(run.limit)) each, an example.", .footnote, color: .lightGray))
        var details: [UIView] = []
        details.append(PlanCard.pair(PlanCard.text("Carrying the source", .footnote, color: .lightGray), PlanCard.text("\(sv(run.crewDose)) µSv", .footnote)))
        details.append(PlanCard.pair(PlanCard.text("Placing the container first", .footnote, color: .lightGray), PlanCard.text("\(sv(run.placingDose)) µSv", .footnote)))
        if !over {                                                          // how close it is, so 98 of 100 doesn't look comfortable
            let spare = Int(run.margin * 100)
            rows.append(PlanCard.text(spare < 1 ? "Breaks if the source is any stronger." : "Breaks if the source is \(spare)% stronger.", bold: true, color: spare < 10 ? .systemOrange : .white))
        }
        if let w = waitingPart(run), w.dose >= 0.15 * w.total {             // a real part of someone's dose: worth moving
            rows.append(PlanCard.text("Person \(w.who) gets \(sv(w.dose)) of their \(sv(w.total)) µSv from waiting."))
            if mine == nil, lesson == nil { rows.append(PlanCard.button("Choose where they wait", "figure.stand") { [weak self] in self?.target = .waiting; self?.stopPlaying() }) }
        }
        if !over, run.needsSomeoneElseToPlace {                             // it changes the plan: never behind a tap
            let lowest = run.people.map(\.totalDose).min() ?? 0
            rows.append(PlanCard.text(lowest + run.placingDose > run.limit ? "Someone else has to place the container first (\(sv(run.placingDose)) µSv)."
                                        : "The person with the highest dose can't also place the container (\(sv(run.placingDose)) µSv).", .footnote, color: .lightGray))
        }
        if !over, needsThickWalls == true { rows.append(PlanCard.text("Counts on 10 cm concrete walls. With thin walls this plan breaks.", .footnote, color: .systemOrange)) }
        if !over, needsThickWalls == false { details.append(PlanCard.text("It also holds if the walls stop nothing.", .footnote, color: .lightGray)) }
        let leak = plan.sourceRateAt1m * LeadShield.transmission(thickness: plan.containerLead)
        details.append(PlanCard.text("The closed container still gives about \(sv(leak)) µSv/h at 1 m.", .footnote, color: .lightGray))
        let isKept = kept.map { !$0.differs(from: run) } ?? false
        let canKeep = !isKept && onSave != nil && mine == nil && lesson == nil      // a "what if" isn't your plan
        if isKept, let name = kept?.name { rows.append(PlanCard.text("✓ Saved as \"\(name)\"", .subheadline)) }
        if canKeep { rows.append(PlanCard.button(kept == nil ? "Save plan" : "Update", "square.and.arrow.down", main: true) { [weak self] in self?.save(run) { self?.finished(run, problem: $0) } }) }
        if lesson != nil {
            rows.append(PlanCard.button("Compare with the saved plan", main: true) { [weak self] in self?.compare() })
            rows.append(PlanCard.side([PlanCard.button("Play again") { [weak self] in self?.play(from: 0) }, PlanCard.button("Change my plan") { [weak self] in self?.stopPlaying() }]))
        } else { rows.append(PlanCard.side([PlanCard.button("Play again", main: !canKeep) { [weak self] in self?.play(from: 0) },
                                   mine == nil ? PlanCard.button("Change") { [weak self] in self?.stopPlaying() } : PlanCard.button("Back to your plan") { [weak self] in self?.backToMine() }])) }
        details.append(PlanCard.text("Dose is counted from the green ring. Your team decides if anyone goes in.", .footnote, color: .lightGray))
        rows.append(PlanCard.more("Not a clearance to go in", details))
        if let problem { rows.insert(PlanCard.text(problem, color: .systemOrange), at: 1) }
        card.fill(rows, alarm: over)
    }
}
