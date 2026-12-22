/*
Scan-to-Plan addition.

The fact sheet on screen (RoomFacts.swift works everything out): five answers at a glance, what to check before entry,
and what a scan can't tell you. Tap a row to see why it's there and which rule or standard asks for it.
Also saved as facts.json next to the scan: that file is what the AI summary will be given later.
*/

import UIKit

final class FactSheetViewController: UITableViewController {

    private let scan: ScanFolder
    private var sheet: FactSheet?

    init(scan: ScanFolder) {
        self.scan = scan
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Before you go in"
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        showMessage("Working it out…")

        // Checking every photo against the floor takes a moment, so it's done off the main thread
        let folder = scan.url
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> Result<FactSheet, Error> in
                Result { try RoomFacts.make(from: folder).sheet }
            }.value
            guard let self else { return }
            switch result {
            case .success(let sheet):
                self.sheet = sheet
                self.tableView.backgroundView = nil
                self.tableView.reloadData()
            case .failure(let error):
                self.showMessage("Couldn't read this scan: \(error.localizedDescription)")
            }
        }
    }

    private func showMessage(_ text: String) {
        let label = UILabel()
        label.text = text
        label.textAlignment = .center
        label.numberOfLines = 0
        label.textColor = .secondaryLabel
        tableView.backgroundView = label
    }

    // MARK: - Table

    override func numberOfSections(in tableView: UITableView) -> Int { sheet == nil ? 0 : 3 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard let sheet else { return 0 }
        return [sheet.facts.count, max(sheet.checks.count, 1), sheet.cannotTell.count][section]
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        ["At a glance", "Check before entry", "This scan can't tell you"][section]
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 0 ? sheet?.note : nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "row", for: indexPath)
        guard let sheet else { return cell }
        var content = cell.defaultContentConfiguration()
        var opens = true
        switch indexPath.section {
        case 0:
            let fact = sheet.facts[indexPath.row]
            content.text = fact.question
            content.textProperties.font = .preferredFont(forTextStyle: .footnote)
            content.textProperties.color = .secondaryLabel
            content.secondaryText = fact.answer
            content.secondaryTextProperties.font = .preferredFont(forTextStyle: .body)
            content.secondaryTextProperties.color = .label
        case 1:
            if sheet.checks.isEmpty {
                content.text = "Nothing on this list. That is not a clearance to enter."
                opens = false
            } else {
                content.text = sheet.checks[indexPath.row].text
                content.image = UIImage(systemName: "exclamationmark.triangle.fill")
                content.imageProperties.tintColor = .systemOrange
            }
        default:
            content.text = sheet.cannotTell[indexPath.row]
            content.image = UIImage(systemName: "questionmark.circle")
            content.imageProperties.tintColor = .secondaryLabel
            opens = false
        }
        cell.contentConfiguration = content
        cell.accessoryType = opens ? .disclosureIndicator : .none
        cell.selectionStyle = opens ? .default : .none
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let sheet else { return }
        let alert: UIAlertController
        if indexPath.section == 0 {
            let fact = sheet.facts[indexPath.row]
            alert = UIAlertController(title: "Why this matters", message: "\(fact.why)\n\nSource: \(fact.source)", preferredStyle: .alert)
        } else if indexPath.section == 1, !sheet.checks.isEmpty {
            alert = UIAlertController(title: sheet.checks[indexPath.row].text, message: sheet.checks[indexPath.row].why, preferredStyle: .alert)
        } else { return }
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}
