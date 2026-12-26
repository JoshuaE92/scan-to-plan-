/*
Scan-to-Plan addition: the page of one training (PRD S7). What it's based on, what you'll do, and Start.
It never shows the saved plan's choices: you see those after you've made your own (Lesson.swift).
*/

import UIKit
import RoomPlan

@MainActor final class TrainingViewController: UIViewController {
    private let training: Training
    private let library = TrainingLibrary.app

    /// From the home screen: a screen of its own
    static func opening(_ training: Training) -> UINavigationController {
        let nav = UINavigationController(rootViewController: TrainingViewController(training))
        nav.modalPresentationStyle = .fullScreen
        return nav
    }

    init(_ training: Training) {
        self.training = training
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Training"
        view.backgroundColor = .systemGroupedBackground
        view.tintColor = HomeStyle.accent
        if navigationController?.viewControllers.first === self {
            navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        }
        let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: UIMenu(children: [
            UIAction(title: "Delete training", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.confirmDelete() },
        ]))
        more.accessibilityLabel = "Training menu"
        navigationItem.rightBarButtonItem = more
        guard let source = library.source(of: training), let job = try? SurveyFiles.readJSON(RetrievalFile.self, from: source.url.appendingPathComponent(RetrievalFile.name)) else {
            let gone = Self.text("The plan this training was made from is gone or damaged.", .body, color: .secondaryLabel)
            gone.textAlignment = .center
            lay(out: [gone], button: nil)
            return
        }
        let room = library.scans.appendingPathComponent(training.scan, isDirectory: true)

        let size = CGSize(width: 390, height: 160)
        let picture = UIImageView(image: RoomPictures.ready(source.url, size: size, withRoute: false))
        picture.backgroundColor = UIColor(red: 0.11, green: 0.13, blue: 0.17, alpha: 1)
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        picture.layer.cornerRadius = HomeStyle.corner
        picture.heightAnchor.constraint(equalTo: picture.widthAnchor, multiplier: size.height / size.width).isActive = true
        for axis in [NSLayoutConstraint.Axis.vertical, .horizontal] { picture.setContentCompressionResistancePriority(.defaultLow, for: axis) }
        if picture.image == nil { Task { [weak picture] in picture?.image = await RoomPictures.make(source.url, size: size, withRoute: false) } }

        var facts = [("Room", RoomInfo.title(of: room)), ("Plan", source.plan.label)]
        if let by = training.by { facts.append(("Planned by", by)) }
        facts += [("Job", "Get a source into a lead container"),
                  ("Source", "\(String(format: "%.0f", job.plan.sourceRateAt1m / PlanPlayer.ratePerCurie)) Ci Cs-137, made up"),
                  ("Limit", DoseWords.limit(job.limit) + " each, an example"),
                  ("Radiation", "SIMULATED")]
        let steps = ["Your robot trainer gives you the job.", "You make the plan: container, way in, people, pole.",
                     "Play it. If someone goes over the limit, change it.", "See your plan next to the saved one."]
        var c = UIButton.Configuration.filled()
        c.title = "Start training"
        c.image = UIImage(systemName: "graduationcap.fill")
        c.imagePadding = 8
        c.cornerStyle = .capsule
        c.baseBackgroundColor = HomeStyle.button
        c.baseForegroundColor = .white
        c.contentInsets = .init(top: 16, leading: 28, bottom: 16, trailing: 28)
        c.titleTextAttributesTransformer = .init { var a = $0; a.font = .capped(.headline); return a }
        let start = UIButton(configuration: c, primaryAction: UIAction { [weak self] _ in self?.start() })
        lay(out: [picture, Self.text(training.title, .title2, bold: true),
                  Self.text("This training is based on", .headline), Self.box(facts.map(Self.fact)),
                  Self.text("What you'll do", .headline), Self.box(steps.enumerated().map { Self.text("\($0 + 1).  \($1)", .subheadline) }),
                  Self.text("The saved plan stays hidden until you've made your own. Practice only, not a qualification.", .footnote, color: .secondaryLabel)], button: start)
    }

    private func start() {
        guard let source = library.source(of: training) else { return }
        let scan = ScanFolder(name: training.scan, url: source.url, finished: source.plan)
        guard let room = try? ScanLibrary.loadRoom(from: scan) else {
            let alert = UIAlertController(title: "Couldn't open this training", message: "Its room file is missing or damaged.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
            return
        }
        navigationController?.pushViewController(WorkspaceARViewController(scan: scan, room: room, training: training), animated: true)
    }

    private func confirmDelete() {
        let alert = UIAlertController(title: "Delete this training?", message: "The room and its plan stay.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Delete", style: .destructive) { [weak self] _ in
            guard let self else { return }
            try? self.library.delete(self.training)
            if self.navigationController?.viewControllers.first === self { self.dismiss(animated: true) } else { self.navigationController?.popViewController(animated: true) }
        })
        present(alert, animated: true)
    }

    // MARK: Making one

    /// Asks for a name and who planned it, then makes the training. `then` gets it
    static func make(from scan: ScanFolder, on screen: UIViewController, then: @escaping (Training) -> Void) {
        guard let plan = scan.finished, !plan.isDraft, TrainingLibrary.canTrain(scan.url) else { return }
        let alert = UIAlertController(title: "Turn this plan into a training", message: "New people get the same room and the same job, and make their own plan. They see yours afterwards.", preferredStyle: .alert)
        alert.addTextField { $0.text = "Get the source out"; $0.placeholder = "Name"; $0.accessibilityLabel = "Name of the training"; $0.clearButtonMode = .always; $0.autocapitalizationType = .sentences }
        alert.addTextField { $0.placeholder = "Planned by (optional)"; $0.accessibilityLabel = "Planned by"; $0.autocapitalizationType = .words }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        let make = UIAlertAction(title: "Make training", style: .default) { [weak alert, weak screen] _ in
            func typed(_ k: Int) -> String { String((alert?.textFields?[k].text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(RoomInfo.longestName)) }
            let new = Training(scan: scan.name, version: plan.version, title: typed(0).isEmpty ? "Get the source out" : typed(0), by: typed(1).isEmpty ? nil : typed(1),
                               made: ISO8601DateFormatter().string(from: Date()))
            do { try TrainingLibrary.app.save(new); then(new) }
            catch {
                let problem = UIAlertController(title: "Couldn't make the training", message: error.localizedDescription, preferredStyle: .alert)
                problem.addAction(UIAlertAction(title: "OK", style: .default))
                screen?.present(problem, animated: true)
            }
        }
        alert.addAction(make)
        alert.preferredAction = make
        screen.present(alert, animated: true)
    }

    // MARK: Pieces

    private func lay(out rows: [UIView], button: UIButton?) {
        let stack = UIStackView(arrangedSubviews: rows), scroll = UIScrollView()
        stack.axis = .vertical; stack.spacing = 12
        for v in rows.dropFirst() where (v as? UILabel)?.font == Self.text("", .headline).font { stack.setCustomSpacing(8, after: v) }
        for v in [stack, scroll] { v.translatesAutoresizingMaskIntoConstraints = false }
        view.addSubview(scroll); scroll.addSubview(stack)
        let inside = scroll.contentLayoutGuide, fill = stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20)
        fill.priority = .init(999)                           // over the labels, which would rather be narrow
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: inside.topAnchor, constant: 8), stack.bottomAnchor.constraint(equalTo: inside.bottomAnchor, constant: -16),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor), fill, stack.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
        ])
        guard let button else { return }
        button.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(button)
        NSLayoutConstraint.activate([button.centerXAnchor.constraint(equalTo: view.centerXAnchor), button.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12)])
        scroll.contentInset.bottom = 80
    }

    private static func text(_ s: String, _ style: UIFont.TextStyle, bold: Bool = false, color: UIColor = .label) -> UILabel {
        let l = UILabel(), base = UIFont.preferredFont(forTextStyle: style)
        l.text = s.unbrokenUnits
        l.font = bold ? base.fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: 0) } ?? base : base
        l.adjustsFontForContentSizeCategory = true
        l.textColor = color
        l.numberOfLines = 0
        return l
    }

    private static func fact(_ f: (String, String)) -> UIView {
        let name = text(f.0, .subheadline, color: .secondaryLabel), value = text(f.1, .subheadline)
        value.textAlignment = .right
        name.setContentCompressionResistancePriority(.init(998), for: .horizontal)
        name.setContentHuggingPriority(.init(998), for: .horizontal)
        let row = UIStackView(arrangedSubviews: [name, value])
        row.spacing = 16; row.alignment = .firstBaseline
        row.isAccessibilityElement = true
        row.accessibilityLabel = "\(f.0): \(f.1)"
        return row
    }

    private static func box(_ rows: [UIView]) -> UIView {
        let stack = UIStackView(arrangedSubviews: rows)
        stack.axis = .vertical; stack.spacing = 10
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = .init(top: 14, leading: 16, bottom: 14, trailing: 16)
        stack.backgroundColor = .secondarySystemGroupedBackground
        stack.layer.cornerRadius = 16
        return stack
    }
}
