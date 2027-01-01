/*
Scan-to-Plan addition: the little panel in the top right corner of "Lead the team" (LeadPlayer.swift). What a control room would watch:
what each person is doing, how much of their dose limit is used up, and what Enrico's meter reads right now.

In the briefing's two lessons about the meter it shows only the meter, so Poppy's card has nothing but what they say.
When the numbers turn yellow and red: TeamStatus.swift. SIMULATED
*/

import UIKit

@MainActor final class TeamStatusPanel: UIView {
    struct Person { let name: String, doing: String, dose: Double, meter: String?, meterStatus: TeamStatus }

    private static let quiet = UIColor(white: 0.78, alpha: 1)
    private static func color(_ s: TeamStatus, else calm: UIColor) -> UIColor {
        s == .danger ? UIColor(red: 1, green: 0.42, blue: 0.38, alpha: 1) : s == .careful ? .systemYellow : calm       // a light red: plain red is hard to read on black
    }
    private static func text(_ style: UIFont.TextStyle, bold: Bool = false, color: UIColor = .white) -> UILabel {
        let l = PlanCard.text("", style, bold: bold, color: color)
        l.numberOfLines = 1; l.adjustsFontSizeToFitWidth = true; l.minimumScaleFactor = 0.7
        return l
    }

    /// One person: name, what they're doing and their dose, then a bar that fills up toward the limit. Enrico also has his meter
    private final class Row: UIStackView {
        let name = TeamStatusPanel.text(.footnote, bold: true), dose = TeamStatusPanel.text(.footnote, bold: true)
        let doing = TeamStatusPanel.text(.caption1, color: TeamStatusPanel.quiet), meter = TeamStatusPanel.text(.caption1, bold: true), bar = UIProgressView(progressViewStyle: .bar)

        init() {
            super.init(frame: .zero)
            axis = .vertical; spacing = 3
            bar.trackTintColor = UIColor.white.withAlphaComponent(0.2)
            bar.layer.cornerRadius = 2.5; bar.clipsToBounds = true
            bar.heightAnchor.constraint(equalToConstant: 5).isActive = true
            let line = UIStackView(arrangedSubviews: [name, doing, dose])
            line.spacing = 5; line.alignment = .firstBaseline
            dose.textAlignment = .right
            for l in [name, dose] { l.setContentCompressionResistancePriority(.required, for: .horizontal); l.setContentHuggingPriority(.required, for: .horizontal) }
            [line, bar, meter].forEach(addArrangedSubview)
            isAccessibilityElement = true
        }
        required init(coder: NSCoder) { fatalError("not used") }
    }

    private let title = TeamStatusPanel.text(.caption2, color: TeamStatusPanel.quiet), big = TeamStatusPanel.text(.title3, bold: true), stack = UIStackView()
    private var rows: [Row] = [], wasDanger = false

    init(people: Int) {
        super.init(frame: .zero)
        overrideUserInterfaceStyle = .dark
        maximumContentSizeCategory = .extraExtraLarge
        backgroundColor = UIColor.black.withAlphaComponent(0.8)
        layer.cornerRadius = 14
        layer.borderColor = UIColor.systemRed.cgColor
        isUserInteractionEnabled = false                    // a tap here still reaches the floor behind it
        isHidden = true
        rows = (0..<people).map { _ in Row() }
        stack.axis = .vertical; stack.spacing = 8
        ([title, big] + rows).forEach(stack.addArrangedSubview)
        stack.setCustomSpacing(4, after: title)
        stack.translatesAutoresizingMaskIntoConstraints = false
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 204),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 9), stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Called every frame, so nothing is touched unless it changed
    private func set(_ l: UILabel, _ s: String, _ c: UIColor) {
        if l.text != s { l.text = s }
        if l.textColor != c { l.textColor = c }
    }

    private func border(_ danger: Bool) {
        guard danger != wasDanger else { return }
        wasDanger = danger
        layer.borderWidth = danger ? 2 : 0
    }

    /// Only the meter: the briefing's lessons on distance and walls
    func show(meter rate: Double) {
        isHidden = false
        for r in rows where !r.isHidden { r.isHidden = true }
        if big.isHidden { big.isHidden = false }
        set(title, "Enrico's meter · SIMULATED", Self.quiet)
        set(big, "\(DoseWords.whole(rate)) µSv/h", Self.color(TeamStatus.meter(rate), else: .white))
        border(false)
    }

    /// `isTight`: the keyboard is open and space is short, so the meter takes the place of what he's doing
    func show(_ people: [Person], limit: Double, isTight: Bool = false) {
        isHidden = false
        if !big.isHidden { big.isHidden = true }
        set(title, "Dose taken, in µSv · SIMULATED", Self.quiet)
        var danger = false
        for (r, p) in zip(rows, people) {
            let status = TeamStatus.dose(p.dose, of: limit), color = Self.color(status, else: .white)
            danger = danger || status == .danger
            if r.isHidden { r.isHidden = false }
            set(r.name, p.name, color)
            set(r.dose, "\(DoseWords.whole(p.dose)) of \(DoseWords.whole(limit))", color)
            let used = Float(TeamStatus.used(p.dose, of: limit)), tint = Self.color(status, else: .systemGreen)
            if abs(r.bar.progress - used) > 0.002 { r.bar.progress = used }
            if r.bar.progressTintColor != tint { r.bar.progressTintColor = tint }
            let meterColor = Self.color(p.meterStatus, else: .white), hidesMeter = isTight || p.meter == nil
            if isTight, let meter = p.meter { set(r.doing, meter, meterColor) } else { set(r.doing, p.doing, Self.quiet) }
            if r.meter.isHidden != hidesMeter { r.meter.isHidden = hidesMeter }
            set(r.meter, p.meter.map { "Reading here: " + $0 } ?? "", meterColor)
            let spoken = "\(p.name), \(p.doing), dose \(r.dose.text ?? "") microsieverts" + (status == .danger ? ", close to the limit" : "") + (p.meter.map { ", meter \($0)" } ?? "")
            if r.accessibilityLabel != spoken { r.accessibilityLabel = spoken }
        }
        border(danger)
    }
}
