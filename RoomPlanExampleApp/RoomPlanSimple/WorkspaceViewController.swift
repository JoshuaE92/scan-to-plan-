/*
Scan-to-Plan addition (not part of the original sample).

Workspace: list the saved scans, import a scan folder, and open one in AR (WorkspaceARViewController).
*/

import UIKit
import RoomPlan
import UniformTypeIdentifiers

final class WorkspaceViewController: UITableViewController, UIDocumentPickerDelegate {

    private var scans: [ScanFolder] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Workspace"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(closeTapped))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Import scan", style: .plain, target: self, action: #selector(importTapped))
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
        reload()
    }

    private func reload() {
        scans = ScanLibrary.list()
        if scans.isEmpty {
            let label = UILabel()
            label.text = "No scans yet.\n\nTap Import scan and pick a scan folder (the one that contains room.json)."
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

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        cell.textLabel?.text = scans[indexPath.row].name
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
            showMessage(title: "Could not read room.json", message: "\(error)")
        }
    }

    private func showMessage(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}
