/*
See LICENSE folder for this sample's licensing information.

Abstract:
Settings view controller for app preferences.
*/

import UIKit

class SettingsViewController: UITableViewController {

    // MARK: - Types

    private enum Section: Int, CaseIterable {
        case scanning
        case smartLabels                // Scan-to-Plan: the Mac that names objects
        case saving
        case language
        case about

        var title: String {
            switch self {
            case .scanning: return L10n.Settings.scanning.localized
            case .smartLabels: return "Smart labels"
            case .saving: return L10n.Settings.saving.localized
            case .language: return L10n.Settings.language.localized
            case .about: return L10n.Settings.about.localized
            }
        }
    }

    private enum ScanningRow: Int, CaseIterable {
        case defaultWifiTracking
    }

    private enum SavingRow: Int, CaseIterable {
        case autoSave
        case iCloudSync
        case exportToiCloudDrive
        case olderRooms                 // Scan-to-Plan: the original app's Saved Rooms screen
    }

    private enum LanguageRow: Int, CaseIterable {
        case appLanguage
    }

    private enum AboutRow: Int, CaseIterable {
        case version
        case resetSettings
    }

    // MARK: - Properties

    private let settings = AppSettings.shared

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Settings.title.localized
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .done,
            target: self,
            action: #selector(dismissSettings)
        )

        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "Cell")
        tableView.register(SwitchCell.self, forCellReuseIdentifier: "SwitchCell")
    }

    // MARK: - Actions

    @objc private func dismissSettings() {
        dismiss(animated: true)
    }

    // MARK: - UITableViewDataSource

    override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard let sectionType = Section(rawValue: section) else { return 0 }
        switch sectionType {
        case .scanning: return ScanningRow.allCases.count
        case .smartLabels: return 1
        case .saving: return SavingRow.allCases.count
        case .language: return LanguageRow.allCases.count
        case .about: return AboutRow.allCases.count
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        Section(rawValue: section)?.title
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let section = Section(rawValue: indexPath.section) else {
            return UITableViewCell()
        }

        switch section {
        case .scanning:
            guard let row = ScanningRow(rawValue: indexPath.row) else { return UITableViewCell() }
            return configureScanningCell(for: row, at: indexPath)

        case .smartLabels: return smartLabelsCell(at: indexPath)

        case .saving:
            guard let row = SavingRow(rawValue: indexPath.row) else { return UITableViewCell() }
            return configureSavingCell(for: row, at: indexPath)

        case .language:
            guard let row = LanguageRow(rawValue: indexPath.row) else { return UITableViewCell() }
            return configureLanguageCell(for: row, at: indexPath)

        case .about:
            guard let row = AboutRow(rawValue: indexPath.row) else { return UITableViewCell() }
            return configureAboutCell(for: row, at: indexPath)
        }
    }

    // MARK: - Cell Configuration

    private func configureScanningCell(for row: ScanningRow, at indexPath: IndexPath) -> UITableViewCell {
        switch row {
        case .defaultWifiTracking:
            let cell = tableView.dequeueReusableCell(withIdentifier: "SwitchCell", for: indexPath) as! SwitchCell
            cell.configure(
                title: L10n.Settings.WiFiTracking.title.localized,
                subtitle: L10n.Settings.WiFiTracking.subtitle.localized,
                isOn: settings.defaultWifiTracking
            ) { [weak self] isOn in
                self?.settings.defaultWifiTracking = isOn
            }
            return cell
        }
    }

    private func configureSavingCell(for row: SavingRow, at indexPath: IndexPath) -> UITableViewCell {
        switch row {
        case .autoSave:
            let cell = tableView.dequeueReusableCell(withIdentifier: "SwitchCell", for: indexPath) as! SwitchCell
            cell.configure(
                title: L10n.Settings.AutoSave.title.localized,
                subtitle: L10n.Settings.AutoSave.subtitle.localized,
                isOn: settings.autoSaveScans
            ) { [weak self] isOn in
                self?.settings.autoSaveScans = isOn
            }
            return cell

        case .iCloudSync:
            let cell = tableView.dequeueReusableCell(withIdentifier: "SwitchCell", for: indexPath) as! SwitchCell
            let subtitle: String
            if settings.isICloudAvailable {
                subtitle = L10n.Settings.ICloud.subtitle.localized
            } else {
                subtitle = L10n.Settings.ICloud.unavailable.localized
            }
            cell.configure(
                title: L10n.Settings.ICloud.title.localized,
                subtitle: subtitle,
                isOn: settings.iCloudSyncEnabled
            ) { [weak self] isOn in
                guard let self = self else { return }
                if isOn && !self.settings.isICloudAvailable {
                    // Show alert that iCloud is not available
                    self.showICloudNotAvailableAlert()
                    // Reset toggle
                    cell.switchControl.setOn(false, animated: true)
                } else {
                    self.settings.iCloudSyncEnabled = isOn
                }
            }
            // Disable toggle if iCloud not available
            cell.switchControl.isEnabled = settings.isICloudAvailable
            return cell

        case .exportToiCloudDrive:
            let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
            cell.textLabel?.text = L10n.Export.allToICloud.localized
            cell.textLabel?.textColor = .systemBlue
            cell.accessoryType = .disclosureIndicator
            return cell

        case .olderRooms:
            let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
            cell.textLabel?.text = "Older saved rooms and 3D exports"
            cell.textLabel?.textColor = .systemBlue
            cell.accessoryType = .disclosureIndicator
            return cell
        }
    }

    private func configureLanguageCell(for row: LanguageRow, at indexPath: IndexPath) -> UITableViewCell {
        switch row {
        case .appLanguage:
            let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
            var content = cell.defaultContentConfiguration()
            content.text = L10n.Settings.AppLanguage.title.localized
            content.secondaryText = settings.appLanguage.displayName
            cell.contentConfiguration = content
            cell.accessoryType = .disclosureIndicator
            return cell
        }
    }

    private func configureAboutCell(for row: AboutRow, at indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
        var content = cell.defaultContentConfiguration()

        switch row {
        case .version:
            content.text = L10n.Settings.version.localized
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
            let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
            content.secondaryText = "\(version) (\(build))"
            cell.selectionStyle = .none

        case .resetSettings:
            content.text = L10n.Settings.reset.localized
            content.textProperties.color = .systemRed
            cell.selectionStyle = .default
        }

        cell.contentConfiguration = content
        return cell
    }

    // MARK: - UITableViewDelegate

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        guard let section = Section(rawValue: indexPath.section) else { return }

        switch section {
        case .smartLabels: askForMac()
        case .saving:
            if let row = SavingRow(rawValue: indexPath.row), row == .exportToiCloudDrive {
                exportAllToiCloudDrive()
            } else if SavingRow(rawValue: indexPath.row) == .olderRooms {
                present(UINavigationController(rootViewController: SavedRoomsViewController()), animated: true)
            }
        case .language:
            if let row = LanguageRow(rawValue: indexPath.row), row == .appLanguage {
                showLanguagePicker()
            }
        case .about:
            if let row = AboutRow(rawValue: indexPath.row), row == .resetSettings {
                confirmResetSettings()
            }
        default:
            break
        }
    }

    // MARK: - Smart labels (Tags/MacLabeler.swift)

    private func smartLabelsCell(at indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
        var content = cell.defaultContentConfiguration()
        content.text = "Your Mac"
        content.secondaryText = MacLink.saved?.address ?? "Not connected: labels are only test labels"
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    private func askForMac(address: String? = nil, code: String? = nil, problem: String? = nil) {
        let saved = MacLink.saved
        let alert = UIAlertController(title: "Your Mac", message: problem ?? "Type what the Mac shows after you start tools/identify/start_server.sh. Photos of the objects go to that Mac over Wi-Fi, nowhere else.", preferredStyle: .alert)
        alert.addTextField {
            $0.placeholder = "Address (MacBook.local:8791)"; $0.text = address ?? saved?.address
            $0.keyboardType = .URL; $0.autocapitalizationType = .none; $0.autocorrectionType = .no; $0.clearButtonMode = .whileEditing
        }
        alert.addTextField { $0.placeholder = "6-digit code"; $0.text = code ?? saved?.code; $0.keyboardType = .numberPad }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if saved != nil {
            alert.addAction(UIAlertAction(title: "Disconnect", style: .destructive) { [weak self] _ in MacLink.saved = nil; self?.tableView.reloadData() })
        }
        alert.addAction(UIAlertAction(title: "Connect", style: .default) { [weak self, weak alert] _ in
            self?.connect(address: alert?.textFields?.first?.text ?? "", code: alert?.textFields?.last?.text ?? "")
        })
        present(alert, animated: true)
    }

    /// Saved only if the Mac answers and takes the code
    private func connect(address: String, code: String) {
        guard let link = MacLink(address: address, code: code) else {
            askForMac(address: address, code: code, problem: "That doesn't look right. The address is like MacBook.local:8791, and the code has 6 digits.")
            return
        }
        let wait = UIAlertController(title: "Looking for your Mac...", message: nil, preferredStyle: .alert)
        present(wait, animated: true)
        Task { @MainActor [weak self] in
            var problem: String?
            do { try await link.check(); MacLink.saved = link } catch { problem = error.localizedDescription }
            wait.dismiss(animated: true) {
                guard let self else { return }
                if let problem { self.askForMac(address: address, code: code, problem: problem); return }
                self.tableView.reloadData()
                let done = UIAlertController(title: "Connected", message: "The next room you open gets its labels from your Mac, about 3 seconds per object. You confirm every one.", preferredStyle: .alert)
                done.addAction(UIAlertAction(title: L10n.Common.ok.localized, style: .default))
                self.present(done, animated: true)
            }
        }
    }

    private func confirmResetSettings() {
        let alert = UIAlertController(
            title: L10n.Settings.ResetConfirm.title.localized,
            message: L10n.Settings.ResetConfirm.message.localized,
            preferredStyle: .alert
        )

        alert.addAction(UIAlertAction(title: L10n.Common.cancel.localized, style: .cancel))
        alert.addAction(UIAlertAction(title: L10n.Settings.ResetConfirm.reset.localized, style: .destructive) { [weak self] _ in
            self?.settings.resetToDefaults()
            self?.tableView.reloadData()
        })

        present(alert, animated: true)
    }

    private func showICloudNotAvailableAlert() {
        let alert = UIAlertController(
            title: L10n.Settings.ICloud.notAvailableTitle.localized,
            message: L10n.Settings.ICloud.notAvailableMessage.localized,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: L10n.Common.ok.localized, style: .default))
        present(alert, animated: true)
    }

    private func showLanguagePicker() {
        let alert = UIAlertController(
            title: L10n.Settings.AppLanguage.title.localized,
            message: L10n.Settings.AppLanguage.subtitle.localized,
            preferredStyle: .actionSheet
        )

        // Add all available languages using the enum
        for language in AppSettings.AppLanguage.allCases {
            alert.addAction(UIAlertAction(title: language.displayName, style: .default) { [weak self] _ in
                self?.changeLanguage(to: language)
            })
        }

        alert.addAction(UIAlertAction(title: L10n.Common.cancel.localized, style: .cancel))

        // For iPad
        if let popoverController = alert.popoverPresentationController {
            popoverController.sourceView = tableView
            popoverController.sourceRect = tableView.rectForRow(at: IndexPath(row: 0, section: Section.language.rawValue))
        }

        present(alert, animated: true)
    }

    private func changeLanguage(to language: AppSettings.AppLanguage) {
        settings.appLanguage = language
        tableView.reloadData()

        // Show restart prompt
        let alert = UIAlertController(
            title: L10n.Settings.LanguageRestart.title.localized,
            message: L10n.Settings.LanguageRestart.message.localized,
            preferredStyle: .alert
        )

        alert.addAction(UIAlertAction(title: L10n.Common.ok.localized, style: .default))

        present(alert, animated: true)
    }

    // MARK: - iCloud Drive Export

    private func exportAllToiCloudDrive() {
        let alert = UIAlertController(
            title: L10n.Export.toICloud.localized,
            message: L10n.Export.toICloudMessage.localized,
            preferredStyle: .alert
        )

        alert.addAction(UIAlertAction(title: L10n.Common.cancel.localized, style: .cancel))
        alert.addAction(UIAlertAction(title: L10n.Viewer.export.localized, style: .default) { [weak self] _ in
            self?.performiCloudDriveExport()
        })

        present(alert, animated: true)
    }

    private func performiCloudDriveExport() {
        // Show progress indicator
        let progressAlert = UIAlertController(
            title: L10n.Export.processing.localized,
            message: L10n.Export.copyingToICloud.localized,
            preferredStyle: .alert
        )
        present(progressAlert, animated: true)

        Task {
            do {
                // Get all saved rooms
                let rooms = RoomStorageManager.shared.getSavedRooms()

                // Get iCloud Drive URL
                guard let iCloudDrive = FileManager.default.url(forUbiquityContainerIdentifier: nil)?
                    .appendingPathComponent("RoomPlanExport") else {
                    throw NSError(domain: "SettingsViewController", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "iCloud Drive not available"])
                }

                // Create export directory
                try FileManager.default.createDirectory(at: iCloudDrive, withIntermediateDirectories: true)

                // Export each room
                var exportedCount = 0
                for room in rooms {
                    let roomDir = iCloudDrive.appendingPathComponent(room.name.replacingOccurrences(of: "/", with: "-"))
                    try? FileManager.default.createDirectory(at: roomDir, withIntermediateDirectories: true)

                    // Copy USDZ file
                    let sourceUSDZ = RoomStorageManager.shared.getRoomFileURL(for: room, filename: "\(room.id.uuidString).usdz")
                    let destUSDZ = roomDir.appendingPathComponent("\(room.name).usdz")
                    try? FileManager.default.copyItem(at: sourceUSDZ, to: destUSDZ)

                    // Copy floor plan
                    let sourceFloorPlan = RoomStorageManager.shared.getRoomFileURL(for: room, filename: "\(room.id.uuidString)_floorplan.png")
                    let destFloorPlan = roomDir.appendingPathComponent("FloorPlan.png")
                    try? FileManager.default.copyItem(at: sourceFloorPlan, to: destFloorPlan)

                    // Copy metadata as JSON
                    let metadata = """
                    {
                        "name": "\(room.name)",
                        "date": "\(room.date)",
                        "walls": \(room.wallCount),
                        "windows": \(room.windowCount),
                        "doors": \(room.doorCount),
                        "objects": \(room.objectCount)
                    }
                    """
                    let metadataURL = roomDir.appendingPathComponent("metadata.json")
                    try? metadata.write(to: metadataURL, atomically: true, encoding: .utf8)

                    exportedCount += 1
                }

                // Dismiss progress and show success
                await MainActor.run {
                    progressAlert.dismiss(animated: true) {
                        let successAlert = UIAlertController(
                            title: L10n.Export.iCloudComplete.localized,
                            message: L10n.Export.iCloudCompleteMessage.localized(exportedCount),
                            preferredStyle: .alert
                        )
                        successAlert.addAction(UIAlertAction(title: L10n.Common.ok.localized, style: .default))
                        self.present(successAlert, animated: true)
                    }
                }

            } catch {
                // Dismiss progress and show error
                await MainActor.run {
                    progressAlert.dismiss(animated: true) {
                        let errorAlert = UIAlertController(
                            title: L10n.Export.error.localized,
                            message: error.localizedDescription,
                            preferredStyle: .alert
                        )
                        errorAlert.addAction(UIAlertAction(title: L10n.Common.ok.localized, style: .default))
                        self.present(errorAlert, animated: true)
                    }
                }
            }
        }
    }
}

// MARK: - SwitchCell

private class SwitchCell: UITableViewCell {

    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let toggleSwitch = UISwitch()
    private var onToggle: ((Bool) -> Void)?

    /// Public access to the switch for external configuration
    var switchControl: UISwitch {
        return toggleSwitch
    }

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        selectionStyle = .none

        titleLabel.font = .systemFont(ofSize: 17)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = .systemFont(ofSize: 13)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 0
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        toggleSwitch.addTarget(self, action: #selector(switchToggled), for: .valueChanged)
        toggleSwitch.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(titleLabel)
        contentView.addSubview(subtitleLabel)
        contentView.addSubview(toggleSwitch)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: toggleSwitch.leadingAnchor, constant: -12),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: toggleSwitch.leadingAnchor, constant: -12),
            subtitleLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),

            toggleSwitch.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            toggleSwitch.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16)
        ])
    }

    func configure(title: String, subtitle: String, isOn: Bool, onToggle: @escaping (Bool) -> Void) {
        titleLabel.text = title
        subtitleLabel.text = subtitle
        toggleSwitch.isOn = isOn
        self.onToggle = onToggle
    }

    @objc private func switchToggled() {
        onToggle?(toggleSwitch.isOn)
    }
}
