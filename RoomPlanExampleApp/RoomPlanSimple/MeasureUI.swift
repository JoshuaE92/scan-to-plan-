/*
Scan-to-Plan addition: the measure tool used by BOTH Workspace and Walkthrough. A view gives it the room's content
entity (scan frame) and, for each tap, a ray in that same frame; the tool does the rest (points, line, distance card).
Math + surfaces: Measure.swift (Mac-tested).
*/

import UIKit
import RealityKit
import simd

final class MeasureTool {
    private(set) var isOn = false
    var onToggle: ((Bool) -> Void)?                       // so the host can restyle its button / close other tools

    private var surfaces: MeasureSurfaces?
    private let includeCeiling: Bool
    private let extraBoxes: () -> [MeasureBox]            // placed equipment counts as a surface
    private weak var host: UIViewController?
    var onPoints: (([SIMD3<Float>]) -> Void)?             // for the others in a live room
    private weak var content: Entity?
    private var points: [(p: SIMD3<Float>, what: String)] = []
    private var markers = Entity()

    private let card = UILabel()
    private let cardBox = UIView()
    private let clearButton = UIButton(type: .system)

    /// `includeCeiling`: true in Walkthrough (you are inside), false in Workspace (you look from outside, a ceiling would block everything)
    /// `cardStack`: where the distance card goes (Workspace's bottom stack). nil = pinned to the bottom of the screen (Walkthrough).
    init(scanFolder: URL, floorY: Float, includeCeiling: Bool, host: UIViewController, cardStack: UIStackView? = nil, extraBoxes: @escaping () -> [MeasureBox] = { [] }) {
        self.surfaces = try? MeasureSurfaces.load(from: scanFolder.appendingPathComponent("room.json"), floorY: floorY)
        self.includeCeiling = includeCeiling
        self.extraBoxes = extraBoxes
        self.host = host
        setupUI(in: host.view, cardStack: cardStack)
    }

    func attach(to content: Entity) {
        self.content = content
        markers.name = "MeasureLayer"
        redraw()
    }

    func toggle() { setOn(!isOn) }

    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        points = []
        redraw()
        if on { showCard("Measure: tap the first point (a wall, the floor, the ceiling, an object…).", canClear: false) }
        else { cardBox.isHidden = true }
        onToggle?(on)
    }

    /// Returns true if the tap was used (measure is on)
    func handleTap(ray: (origin: SIMD3<Float>, direction: SIMD3<Float>)?) -> Bool {
        guard isOn else { return false }
        guard let ray, let surfaces else {
            showCard(surfaces == nil ? "This scan has no room.json to measure." : "Tap on the room.", canClear: !points.isEmpty)
            return true
        }
        guard let hit = surfaces.hit(origin: ray.origin, direction: ray.direction, extra: extraBoxes(), includeCeiling: includeCeiling) else {
            showCard("Nothing there (the scan has no surface in that direction). Tap a wall, floor, ceiling or object.", canClear: !points.isEmpty)
            return true
        }
        if points.count >= 2 { points = [] }                // a third tap starts a new measurement
        points.append((hit.point, hit.what))
        redraw()
        if points.count == 1 {
            showCard(String(format: "Point 1 on the %@ (height %.2f m above the floor). Tap the second point.", hit.what, hit.point.y - surfaces.floorY), canClear: true)
        } else {
            let m = Measurement(a: points[0].p, b: points[1].p, whatA: points[0].what, whatB: points[1].what)
            showCard(m.text + "\nTap anywhere for a new measurement. Accuracy is the scan's (a few cm on walls, more on small objects).", canClear: true)
        }
        return true
    }

    // MARK: Drawing

    private func redraw() {
        onPoints?(points.map(\.p))
        markers.removeFromParent()
        markers = Entity()
        markers.name = "MeasureLayer"
        for (i, pt) in points.enumerated() {
            let ball = ModelEntity(mesh: .generateSphere(radius: 0.05),
                                   materials: [UnlitMaterial(color: i == 0 ? UIColor.systemCyan : UIColor.systemYellow)])
            ball.position = pt.p
            markers.addChild(ball)
        }
        if points.count == 2 {
            markers.addChild(EquipmentModels.bar(points[0].p, points[1].p, thick: [0.02, 0.02], UIColor.systemYellow))
            // a floor-level shadow line, so a diagonal reads as a height plus a run
            let a = SIMD3(points[0].p.x, points[0].p.y, points[0].p.z), b = SIMD3(points[1].p.x, points[0].p.y, points[1].p.z)
            if simd_length(a - b) > 0.05 { markers.addChild(EquipmentModels.bar(a, b, thick: [0.008, 0.008], UIColor.white.withAlphaComponent(0.8))) }
        }
        content?.addChild(markers)
    }

    // MARK: Card

    private func showCard(_ text: String, canClear: Bool) {
        card.text = text
        clearButton.isHidden = !canClear
        cardBox.isHidden = false
        if let view = host?.view, cardBox.superview === view { view.bringSubviewToFront(cardBox) }
    }

    private func setupUI(in view: UIView, cardStack: UIStackView?) {
        cardBox.backgroundColor = UIColor.black.withAlphaComponent(0.78)
        cardBox.layer.cornerRadius = 12
        cardBox.isHidden = true
        cardBox.translatesAutoresizingMaskIntoConstraints = false
        card.textColor = .white
        card.font = .systemFont(ofSize: 13, weight: .medium)
        card.numberOfLines = 0
        var clear = UIButton.Configuration.filled()
        clear.title = "Clear"
        clear.baseBackgroundColor = UIColor(white: 0.3, alpha: 1)
        clear.baseForegroundColor = .white
        clear.cornerStyle = .capsule
        clearButton.configuration = clear
        clearButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.points = []
            self.redraw()
            self.showCard("Measure: tap the first point.", canClear: false)
        }, for: .touchUpInside)
        let row = UIStackView(arrangedSubviews: [card, clearButton])
        row.axis = .horizontal
        row.spacing = 10
        row.alignment = .center
        clearButton.setContentHuggingPriority(.required, for: .horizontal)
        row.translatesAutoresizingMaskIntoConstraints = false
        cardBox.addSubview(row)
        if let cardStack { cardStack.addArrangedSubview(cardBox) } else {
            view.addSubview(cardBox)
            let g = view.safeAreaLayoutGuide
            NSLayoutConstraint.activate([
                cardBox.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 10),
                cardBox.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -10),
                cardBox.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -10),
            ])
        }
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: cardBox.topAnchor, constant: 10),
            row.leadingAnchor.constraint(equalTo: cardBox.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: cardBox.trailingAnchor, constant: -10),
            row.bottomAnchor.constraint(equalTo: cardBox.bottomAnchor, constant: -10),
        ])
    }
}
