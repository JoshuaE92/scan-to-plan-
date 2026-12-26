//
//  HomeViewController.swift
//  RoomPlanSimple
//
//  Home screen: your rooms first (rewritten for Scan-to-Plan)
//

import UIKit
import RoomPlan

/// Scan-to-Plan: the look of the home screen. One accent color, the violet of the route, because red to green already mean radiation.
enum HomeStyle {
    static let accent = UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.68, green: 0.54, blue: 1.0, alpha: 1)
        : UIColor(red: 0.42, green: 0.24, blue: 0.86, alpha: 1) }
    static let button = UIColor(red: 0.42, green: 0.24, blue: 0.86, alpha: 1)       // under white text, light and dark mode
    static let corner: CGFloat = 20
}

/// Home, from top to bottom: the room you worked on last (big), a few more, the robot survey.
/// New scan is a button at the bottom, only on a phone that can scan.
@MainActor
class HomeViewController: UIViewController {

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let roomsStack = UIStackView(), trainingStack = UIStackView()
    private let newScanButton = UIButton(type: .system)
    private let canScan = RoomCaptureSession.isSupported
    private static let roomsShown = 4
    private var isStartingScan = false

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Scan-to-Plan"
        view.backgroundColor = .systemGroupedBackground
        view.tintColor = HomeStyle.accent
        setupNavigationBar()
        setupScrollView()
        if canScan { setupNewScanButton() }

        let about = UILabel()
        about.text = "See the danger in a scanned room and plan the job before anyone goes in."
        about.font = .preferredFont(forTextStyle: .subheadline)
        about.adjustsFontForContentSizeCategory = true
        about.textColor = .secondaryLabel
        about.numberOfLines = 0
        contentStack.addArrangedSubview(about)
        contentStack.addArrangedSubview(header("Rooms", button: "See all") { [weak self] in self?.showWorkspace() })
        roomsStack.axis = .vertical
        roomsStack.spacing = 12
        contentStack.addArrangedSubview(roomsStack)
        contentStack.setCustomSpacing(32, after: roomsStack)
        contentStack.addArrangedSubview(header("Training"))
        trainingStack.axis = .vertical
        trainingStack.spacing = 12
        contentStack.addArrangedSubview(trainingStack)
        contentStack.setCustomSpacing(32, after: trainingStack)
        contentStack.addArrangedSubview(header("Real robot data"))
        contentStack.addArrangedSubview(robotRow())
        if !canScan { contentStack.addArrangedSubview(cannotScanNote()) }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        showRooms()
        showTrainings()
    }

    // MARK: - Setup

    private func setupNavigationBar() {
        let settings = UIBarButtonItem(image: UIImage(systemName: "gearshape"), style: .plain, target: self, action: #selector(showSettings))
        settings.accessibilityLabel = L10n.Settings.title.localized
        let help = UIBarButtonItem(image: UIImage(systemName: "questionmark"), style: .plain, target: self, action: #selector(showHelp))
        help.accessibilityLabel = L10n.Help.title.localized
        navigationItem.rightBarButtonItems = [settings, help]
    }

    private func setupScrollView() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        view.addSubview(scrollView)
        contentStack.axis = .vertical
        contentStack.spacing = 12
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)
        let inside = scrollView.contentLayoutGuide
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            contentStack.topAnchor.constraint(equalTo: inside.topAnchor, constant: 8),
            contentStack.bottomAnchor.constraint(equalTo: inside.bottomAnchor, constant: -24),
            contentStack.centerXAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerXAnchor),
            contentStack.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            contentStack.widthAnchor.constraint(lessThanOrEqualToConstant: 640),       // iPad, Mac and landscape: not wall to wall
        ])
        let fill = contentStack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20)
        fill.priority = .defaultHigh
        fill.isActive = true
    }

    /// Always in reach of the thumb. The list scrolls behind it.
    private func setupNewScanButton() {
        var c = UIButton.Configuration.filled()
        c.title = "New scan"
        c.image = UIImage(systemName: "viewfinder")
        c.imagePadding = 8
        c.cornerStyle = .capsule
        c.baseBackgroundColor = HomeStyle.button
        c.baseForegroundColor = .white
        c.contentInsets = .init(top: 16, leading: 28, bottom: 16, trailing: 28)
        c.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = .capped(.headline); return a }
        newScanButton.configuration = c
        newScanButton.addTarget(self, action: #selector(startScan), for: .touchUpInside)
        newScanButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(newScanButton)
        NSLayoutConstraint.activate([
            newScanButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            newScanButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
        ])
        scrollView.contentInset.bottom = 80
    }

    // MARK: - Pieces

    private func header(_ text: String, button: String? = nil, action: (() -> Void)? = nil) -> UIView {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .title2).bold
        label.adjustsFontForContentSizeCategory = true
        label.accessibilityTraits = .header
        let row = UIStackView(arrangedSubviews: [label])
        row.alignment = .firstBaseline
        row.distribution = .equalSpacing
        if let button, let action {
            let more = UIButton(type: .system, primaryAction: UIAction(title: button) { _ in action() })
            more.titleLabel?.font = .preferredFont(forTextStyle: .body)
            more.titleLabel?.adjustsFontForContentSizeCategory = true
            more.accessibilityLabel = "See all rooms, join or import"
            more.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            row.addArrangedSubview(more)
        }
        return row
    }

    /// A rounded surface that dims while it's pressed
    private func card(_ content: UIView, label: String, action: @escaping () -> Void) -> UIView {
        let card = HomeCard()
        card.accessibilityLabel = label
        card.addAction(UIAction { _ in action() }, for: .touchUpInside)
        content.isUserInteractionEnabled = false
        content.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: card.topAnchor),
            content.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: card.trailingAnchor),
        ])
        return card
    }

    private func robotRow() -> UIView {
        var c = UIListContentConfiguration.subtitleCell()
        c.text = "Robot survey"
        c.secondaryText = "Real readings from a real robot"
        c.textProperties.font = .preferredFont(forTextStyle: .headline)
        c.secondaryTextProperties.color = .secondaryLabel
        c.image = UIImage(systemName: "dot.radiowaves.left.and.right")
        c.imageProperties.tintColor = HomeStyle.accent
        c.imageProperties.preferredSymbolConfiguration = .init(pointSize: 22, weight: .medium)
        c.directionalLayoutMargins = .init(top: 16, leading: 16, bottom: 16, trailing: 16)
        return card(UIListContentView(configuration: c), label: "Robot survey, real readings from a real robot") { [weak self] in
            self?.present(RobotSurveyViewController.opening(), animated: true)
        }
    }

    private func cannotScanNote() -> UIView {
        let label = UILabel()
        label.text = "This device has no LiDAR, so it can't make a new scan. Everything else works here."
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        return label
    }

    // MARK: - Rooms

    private func showRooms() {
        roomsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let rooms = ScanLibrary.list().prefix(Self.roomsShown)
        if let first = rooms.first { roomsStack.addArrangedSubview(bigCard(first)) } else { roomsStack.addArrangedSubview(emptyCard()) }
        for room in rooms.dropFirst() { roomsStack.addArrangedSubview(smallCard(room)) }
    }

    // MARK: - Training (TrainingLibrary.swift): plans someone turned into practice

    private func showTrainings() {
        trainingStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let all = TrainingLibrary.app.list()
        for t in all { trainingStack.addArrangedSubview(trainingCard(t)) }
        if all.isEmpty { trainingStack.addArrangedSubview(noTraining()) }
    }

    private func trainingCard(_ t: Training) -> UIView {
        let room = RoomInfo.title(of: TrainingLibrary.app.scans.appendingPathComponent(t.scan, isDirectory: true))
        let words = "Based on \(room), version \(t.version)" + (t.by.map { ", planned by \($0)" } ?? "")
        let made = card(UIListContentView(configuration: trainingLook(t.title, words)), label: "Training: \(t.title). \(words)") { [weak self] in
            self?.present(TrainingViewController.opening(t), animated: true)
        }
        made.backgroundColor = HomeStyle.button                         // never mistaken for a room
        return made
    }

    private func trainingLook(_ title: String, _ words: String) -> UIListContentConfiguration {
        var c = UIListContentConfiguration.subtitleCell()
        c.text = title
        c.secondaryText = words
        c.textProperties.font = .preferredFont(forTextStyle: .headline)
        c.textProperties.color = .white
        c.secondaryTextProperties.color = UIColor.white.withAlphaComponent(0.85)
        c.textToSecondaryTextVerticalPadding = 4
        c.image = UIImage(systemName: "graduationcap.fill")
        c.imageProperties.tintColor = .white
        c.imageProperties.preferredSymbolConfiguration = .init(pointSize: 22, weight: .medium)
        c.directionalLayoutMargins = .init(top: 16, leading: 16, bottom: 16, trailing: 16)
        return c
    }

    private func noTraining() -> UIView {
        let label = UILabel()
        label.text = "None yet. In a room, tap Plan, then Get the source out. Keep the plan, tap Finish, and turn it into a training."
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        return label
    }

    private func open(_ room: ScanFolder) {
        present(WorkspaceViewController.opening(ScanLibrary.current(of: room.name)), animated: true)
    }

    /// The newest room: a wide picture of the model with its name under it
    private func bigCard(_ room: ScanFolder) -> UIView {
        let size = CGSize(width: 390, height: 230)
        let picture = UIImageView(image: RoomPictures.ready(room.url, size: size))
        picture.backgroundColor = UIColor(red: 0.11, green: 0.13, blue: 0.17, alpha: 1)       // the picture's own background
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        picture.setContentHuggingPriority(.defaultLow, for: .vertical)
        picture.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        picture.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        picture.heightAnchor.constraint(equalTo: picture.widthAnchor, multiplier: size.height / size.width).isActive = true

        // The heat map is never shown without saying so (sources.json = we simulated it)
        let isSimulated = ["heatmap.json", "sources.json"].allSatisfy { FileManager.default.fileExists(atPath: room.url.appendingPathComponent($0).path) }
        if isSimulated { addSimulatedBadge(to: picture) }

        var c = UIListContentConfiguration.subtitleCell()
        c.text = room.title
        c.secondaryText = room.status
        c.textProperties.font = .preferredFont(forTextStyle: .headline)
        c.secondaryTextProperties.font = .preferredFont(forTextStyle: .subheadline)
        c.secondaryTextProperties.color = .secondaryLabel
        c.textToSecondaryTextVerticalPadding = 2
        c.directionalLayoutMargins = .init(top: 12, leading: 16, bottom: 14, trailing: 16)
        let column = UIStackView(arrangedSubviews: [picture, UIListContentView(configuration: c)])
        column.axis = .vertical
        if picture.image == nil {
            Task { [weak picture] in
                let image = await RoomPictures.make(room.url, size: size)
                guard let picture else { return }
                UIView.transition(with: picture, duration: 0.2, options: .transitionCrossDissolve) { picture.image = image }
            }
        }
        return card(column, label: "\(room.title), \(room.status)\(isSimulated ? ", simulated radiation" : "")") { [weak self] in self?.open(room) }
    }

    private func addSimulatedBadge(to picture: UIView) {
        let label = UILabel()
        label.text = "SIMULATED"
        label.font = .systemFont(ofSize: 11, weight: .bold)
        label.textColor = .white
        let badge = UIView()
        badge.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        badge.layer.cornerRadius = 11
        for v in [label, badge] { v.translatesAutoresizingMaskIntoConstraints = false }
        badge.addSubview(label)
        picture.addSubview(badge)
        NSLayoutConstraint.activate([
            badge.topAnchor.constraint(equalTo: picture.topAnchor, constant: 12),
            badge.leadingAnchor.constraint(equalTo: picture.leadingAnchor, constant: 12),
            badge.heightAnchor.constraint(equalToConstant: 22),
            label.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: badge.leadingAnchor, constant: 9),
            label.trailingAnchor.constraint(equalTo: badge.trailingAnchor, constant: -9),
        ])
    }

    private func smallCard(_ room: ScanFolder) -> UIView {
        let ready = RoomPictures.ready(room.url)
        let content = UIListContentView(configuration: RoomRow.content(room, picture: ready))
        if ready == nil {
            Task { [weak content] in
                let picture = await RoomPictures.make(room.url)
                content?.configuration = RoomRow.content(room, picture: picture)
            }
        }
        return card(content, label: "\(room.title), \(room.status)") { [weak self] in self?.open(room) }
    }

    private func emptyCard() -> UIView {
        var c = UIListContentConfiguration.subtitleCell()
        c.text = "No rooms yet"
        c.secondaryText = canScan ? "Tap New scan, or tap here to import one or join someone's live room." : "Tap here to import a scan or join someone's live room."
        c.textProperties.font = .preferredFont(forTextStyle: .headline)
        c.secondaryTextProperties.color = .secondaryLabel
        c.image = UIImage(systemName: "cube.transparent")
        c.imageProperties.tintColor = HomeStyle.accent
        c.directionalLayoutMargins = .init(top: 24, leading: 16, bottom: 24, trailing: 16)
        return card(UIListContentView(configuration: c), label: "No rooms yet. Import or join one") { [weak self] in self?.showWorkspace() }
    }

    // MARK: - Actions

    @objc private func startScan() {
        guard !isStartingScan else { return }

        guard RoomCaptureSession.isSupported else {
            showUnsupportedDeviceAlert()
            return
        }

        // Load from Main.storyboard since HomeViewController is created programmatically
        let storyboard = UIStoryboard(name: "Main", bundle: nil)
        guard let viewController = storyboard.instantiateViewController(
            withIdentifier: "RoomCaptureViewNavigationController") as? UINavigationController else {
            showError(message: "Unable to start scanning - RoomCaptureViewController not found in storyboard")
            #if DEBUG
            print("❌ Failed to load RoomCaptureViewNavigationController from Main.storyboard")
            #endif
            return
        }

        viewController.modalPresentationStyle = .fullScreen
        present(viewController, animated: true)
    }

    @objc private func showWorkspace() {
        present(WorkspaceViewController.opening(), animated: true)
    }

    @objc private func showSettings() {
        let settingsVC = SettingsViewController(style: .insetGrouped)
        let navController = UINavigationController(rootViewController: settingsVC)
        present(navController, animated: true)
    }

    @objc private func showHelp() {
        let helpVC = HelpViewController()
        let navController = UINavigationController(rootViewController: helpVC)
        present(navController, animated: true)
    }

    // MARK: - Alerts

    private func showUnsupportedDeviceAlert() {
        let alert = UIAlertController(
            title: L10n.Alert.unsupportedDeviceTitle.localized,
            message: L10n.Alert.unsupportedDeviceMessage.localized,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: L10n.Common.ok.localized, style: .default))
        present(alert, animated: true)
    }

    private func showError(message: String) {
        let alert = UIAlertController(
            title: L10n.Common.error.localized,
            message: message,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: L10n.Common.ok.localized, style: .default))
        present(alert, animated: true)
    }
}

private final class HomeCard: UIControl {
    init() {
        super.init(frame: .zero)
        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerRadius = HomeStyle.corner
        layer.cornerCurve = .continuous
        clipsToBounds = true
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }
}

private extension UIFont {
    var bold: UIFont { fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: 0) } ?? self }
}
