/*
Scan-to-Plan addition (not part of the original sample).

My rooms: every room with a picture of it, import a scan folder, and open one in AR (WorkspaceARViewController).
Also here: the row that shows a room (home screen, this list, versions), the versions of one room, and rename.
*/

import UIKit
import RoomPlan
import UniformTypeIdentifiers

final class WorkspaceViewController: UITableViewController, UIDocumentPickerDelegate {

    private var scans: [ScanFolder] = []
    private static let damaged = "Its room file is missing or damaged. If you have the scan folder somewhere else, import it again."

    /// The list, or with a scan: that room already open, and Back goes to the list.
    /// Full screen, so dragging the model can't pull the screen down, and the home screen refreshes when it closes.
    static func opening(_ scan: ScanFolder? = nil) -> UINavigationController {
        let nav = UINavigationController(rootViewController: WorkspaceViewController(style: .insetGrouped))
        nav.modalPresentationStyle = .fullScreen
        if let scan {
            if let room = try? ScanLibrary.loadRoom(from: scan) { nav.pushViewController(WorkspaceARViewController(scan: scan, room: room), animated: false) }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak nav] in (nav?.topViewController as? WorkspaceViewController)?.showMessage(title: "Couldn't open this room", message: damaged) } }
        }
        return nav
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "My rooms"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(closeTapped))
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(title: "Import scan", style: .plain, target: self, action: #selector(importTapped)),
            UIBarButtonItem(title: "Join", primaryAction: UIAction { [weak self] _ in self?.joinTapped() }),
        ]
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
    }

    /// Also when coming back from a scan: it may have been finished meanwhile
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload()
    }

    private func reload() {
        scans = ScanLibrary.list()
        if scans.isEmpty {
            let label = UILabel()
            label.text = "No scans yet.\n\nScan a room from the home screen, or tap Import scan and pick a scan folder (the one that contains room.json)."
            label.numberOfLines = 0
            label.textAlignment = .center
            label.textColor = .secondaryLabel
            tableView.backgroundView = label
        } else {
            tableView.backgroundView = nil
        }
        tableView.reloadData()
    }

    // MARK: - Actions

    @objc private func closeTapped() {
        dismiss(animated: true)
    }

    /// Someone nearby has a room live: get it and open it
    private func joinTapped() {
        LiveUI.withName(on: self) { [weak self] name in
            let join = JoinViewController(name: name) { [weak self] scan in
                do { self?.navigationController?.pushViewController(WorkspaceARViewController(scan: scan, room: try ScanLibrary.loadRoom(from: scan)), animated: true) }
                catch { LiveSession.shared.stop(); self?.showMessage(title: "Couldn't open this room", message: Self.damaged) }
            }
            self?.present(UINavigationController(rootViewController: join), animated: true)
        }
    }

    @objc private func importTapped() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let picked = urls.first else { return }

        // Copying can take a while (keyframe photos are large), so show progress and do it off the main thread
        let progress = UIAlertController(title: "Importing...", message: "Copying the scan folder into the app.", preferredStyle: .alert)
        present(progress, animated: true)

        Task.detached {
            let result = Result { try ScanLibrary.importFolder(from: picked) }
            await MainActor.run {
                progress.dismiss(animated: true) {
                    switch result {
                    case .success: self.reload()
                    case .failure(let error): self.showMessage(title: "Import failed", message: error.localizedDescription)
                    }
                }
            }
        }
    }

    // MARK: - Table

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        scans.count
    }

    /// Press and hold a room
    override func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        let scan = scans[indexPath.row]
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            UIMenu(children: [
                UIAction(title: "Make a copy", image: UIImage(systemName: "plus.square.on.square")) { _ in
                    do { _ = try ScanLibrary.copy(scan); self?.reload() }
                    catch { self?.showMessage(title: "Couldn't make a copy", message: error.localizedDescription) }
                },
                UIAction(title: "Rename", image: UIImage(systemName: "character.cursor.ibeam")) { _ in
                    guard let self else { return }
                    RoomActions.rename(scan, on: self) { [weak self] in self?.reload() }
                },
            ])
        })
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        RoomRow.show(scans[indexPath.row], in: cell)
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let scan = scans[indexPath.row]
        do {
            let room = try ScanLibrary.loadRoom(from: scan)
            navigationController?.pushViewController(WorkspaceARViewController(scan: scan, room: room), animated: true)
        } catch {
            showMessage(title: "Couldn't open this room", message: Self.damaged)
        }
    }

    private func showMessage(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

// MARK: - One room as a row: picture, name, what state it's in

@MainActor
enum RoomRow {
    nonisolated static let pictureSize = CGSize(width: 112, height: 84)

    static func content(_ scan: ScanFolder, title: String? = nil, picture: UIImage?) -> UIListContentConfiguration {
        var c = UIListContentConfiguration.subtitleCell()
        c.text = title ?? scan.title
        c.textProperties.font = .preferredFont(forTextStyle: .headline)
        c.secondaryText = title == nil ? scan.status : nil
        c.secondaryTextProperties.color = .secondaryLabel
        c.secondaryTextProperties.numberOfLines = 0
        c.textToSecondaryTextVerticalPadding = 4
        c.image = picture ?? UIImage(systemName: "cube.transparent")
        c.imageProperties.maximumSize = pictureSize
        c.imageProperties.reservedLayoutSize = pictureSize
        c.imageProperties.cornerRadius = 8
        c.imageProperties.tintColor = .tertiaryLabel
        c.imageToTextPadding = 12
        return c
    }

    /// The row right away, its picture as soon as it's drawn
    static func show(_ scan: ScanFolder, title: String? = nil, in cell: UITableViewCell) {
        let ready = RoomPictures.ready(scan.url)
        cell.contentConfiguration = content(scan, title: title, picture: ready)
        cell.accessibilityIdentifier = scan.url.path         // cells are reused: the picture may arrive when it shows another room
        guard ready == nil else { return }
        Task { [weak cell] in
            let picture = await RoomPictures.make(scan.url)
            guard let cell, cell.accessibilityIdentifier == scan.url.path else { return }
            cell.contentConfiguration = content(scan, title: title, picture: picture)
        }
    }
}

/// Draws each picture once (RoomPicture.swift) and keeps it until the room changes
enum RoomPictures {
    private static let memory = NSCache<NSString, UIImage>()
    private static let queue = DispatchQueue(label: "room-pictures", qos: .userInitiated)       // one at a time

    /// Changes when anything in the picture does
    private static func key(_ folder: URL, _ size: CGSize, _ withRoute: Bool) -> NSString {
        let times = ["room.json", "heatmap.json", "tags.json", "route.json", "equipment.json"].map { name -> String in
            let date = (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path))?[.modificationDate] as? Date
            return date.map { String(Int($0.timeIntervalSince1970 * 1000)) } ?? "-"
        }
        return (folder.path + times.joined(separator: " ") + " \(Int(size.width))x\(Int(size.height))\(withRoute ? "" : " no route")") as NSString
    }

    /// `withRoute` false = a training: its page doesn't show the saved plan's path
    static func ready(_ folder: URL, size: CGSize = RoomRow.pictureSize, withRoute: Bool = true) -> UIImage? { memory.object(forKey: key(folder, size, withRoute)) }

    static func make(_ folder: URL, size: CGSize = RoomRow.pictureSize, withRoute: Bool = true) async -> UIImage? {
        await withCheckedContinuation { done in
            queue.async {
                let key = key(folder, size, withRoute)
                if let image = memory.object(forKey: key) { done.resume(returning: image); return }
                let pixels = CGSize(width: size.width * 3, height: size.height * 3)
                let image = RoomPicture.draw(folder: folder, size: pixels, withRoute: withRoute).map { UIImage(cgImage: $0, scale: 3, orientation: .up) }
                if let image { memory.setObject(image, forKey: key) }
                done.resume(returning: image)
            }
        }
    }
}

@MainActor
enum RoomActions {
    static func rename(_ scan: ScanFolder, on screen: UIViewController, then: @escaping () -> Void) {
        let alert = UIAlertController(title: "Rename room", message: nil, preferredStyle: .alert)
        alert.addTextField { $0.text = scan.title; $0.autocapitalizationType = .sentences; $0.clearButtonMode = .always }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak alert, weak screen] _ in
            guard let name = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return }
            do { try ScanLibrary.rename(scan, to: String(name.prefix(RoomInfo.longestName))); then() }
            catch {
                let problem = UIAlertController(title: "Couldn't rename it", message: error.localizedDescription, preferredStyle: .alert)
                problem.addAction(UIAlertAction(title: "OK", style: .default))
                screen?.present(problem, animated: true)
            }
        })
        screen.present(alert, animated: true)
    }
}

// MARK: - The versions of one room

final class VersionsViewController: UITableViewController {
    private let scan: ScanFolder
    private let onPick: (ScanFolder) -> Void
    private var groups: [(title: String, rows: [(title: String, scan: ScanFolder)])] = []

    init(scan: ScanFolder, onPick: @escaping (ScanFolder) -> Void) {
        self.scan = scan
        self.onPick = onPick
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Versions"
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")

        let versions = PlanVersions.all(in: scan.home).reversed().map { (title: $0.plan.label, scan: ScanFolder(name: scan.name, url: $0.url, finished: $0.plan)) }
        let drafts = PlanVersions.drafts(in: scan.home).reversed().map { (title: $0.plan.label, scan: ScanFolder(name: scan.name, url: $0.url, finished: $0.plan)) }
        if PlanVersions.isEditing(scan.home) {
            let working = ScanFolder(name: scan.name, url: scan.home)
            groups.append(("Now", [(working.status, working)]))
        }
        if !versions.isEmpty { groups.append(("Finished", Array(versions))) }
        if !drafts.isEmpty { groups.append(("Unfinished work that was kept", Array(drafts))) }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { groups.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { groups[section].rows.count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { groups[section].title }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == groups.count - 1 ? "Tap one to look at it. Nothing changes unless you tap Restore there." : nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        let row = groups[indexPath.section].rows[indexPath.row]
        RoomRow.show(row.scan, title: row.title, in: cell)
        cell.accessoryType = row.scan.url.path == scan.url.path ? .checkmark : .none       // the one that's open
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let picked = groups[indexPath.section].rows[indexPath.row].scan
        dismiss(animated: true) { [onPick, scan] in if picked.url.path != scan.url.path { onPick(picked) } }
    }
}
