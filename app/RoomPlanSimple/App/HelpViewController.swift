/*
Scan-to-Plan addition: what the app is and how to use it, on one page. (The original app's help was about features we don't show.)
*/

import UIKit

final class HelpViewController: UITableViewController {

    private static let pages: [(title: String?, rows: [(symbol: String, title: String, text: String)])] = [
        (nil, [("cube.transparent", "What this app does", "It turns a scan of a room into a 3D model, shows where the radiation is, and lets you plan and test a job before anyone goes in.")]),
        ("How to use it", [
            ("1.circle.fill", "Open a room", "Tap one on the home screen, then tap a table or the floor to place it. Pinch, twist and drag to look around."),
            ("2.circle.fill", "See what's dangerous", "Tap Rundown and the robot walks you through it. Tap the robot to ask it something."),
            ("3.circle.fill", "Plan", "Tap Plan. Route is a quick check: how much dose does this path give? Source is the whole job: plan how to get it out, play it, and save it."),
            ("4.circle.fill", "Look from inside", "Tap Tools, then Walk inside, to stand in the room at life size."),
            ("5.circle.fill", "Finish", "Finish keeps this version forever. Edit starts the next one."),
        ]),
        ("What the words mean", [
            ("rays", "µSv and µSv/h", "Microsieverts: how much radiation dose a person gets. Per hour (µSv/h) is how fast. 10 µSv is 1 mrem."),
            ("person.badge.clock", "Limit", "The most one person may get in one job. The app starts with 1,000 µSv (100 mrem) as an example. Your team sets the real one."),
            ("thermometer.medium", "Low, raised, high", "Raised is above 50 µSv/h and high is above 1,000 µSv/h, the levels DOE uses to mark areas. Low doesn't mean safe."),
            ("square.stack.3d.up", "Floor colors", "They compare places in this room: red is its highest estimate, green its lowest. Green doesn't mean safe."),
        ]),
        ("Good to know", [
            ("exclamationmark.triangle", "The radiation is SIMULATED", "A phone can't measure radiation. The app makes up a source and works out the readings. Nothing here is a clearance to go in."),
            ("viewfinder", "Scanning", "New scans need an iPhone or iPad with LiDAR (a Pro model). Everything else works on any phone."),
        ]),
    ]

    init() { super.init(style: .insetGrouped) }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Help"
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
        tableView.allowsSelection = false
    }

    override func numberOfSections(in tableView: UITableView) -> Int { Self.pages.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { Self.pages[section].rows.count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { Self.pages[section].title }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath), row = Self.pages[indexPath.section].rows[indexPath.row]
        var c = UIListContentConfiguration.subtitleCell()
        c.text = row.title
        c.textProperties.font = .preferredFont(forTextStyle: .headline)
        c.secondaryText = row.text
        c.secondaryTextProperties.font = .preferredFont(forTextStyle: .subheadline)
        c.secondaryTextProperties.color = .secondaryLabel
        c.secondaryTextProperties.numberOfLines = 0
        c.textToSecondaryTextVerticalPadding = 4
        c.image = UIImage(systemName: row.symbol)
        c.imageProperties.tintColor = HomeStyle.accent
        c.imageProperties.reservedLayoutSize.width = 28
        cell.contentConfiguration = c
        return cell
    }
}
