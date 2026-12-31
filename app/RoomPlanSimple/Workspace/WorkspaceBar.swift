/*
Scan-to-Plan addition: everything at the bottom of the Workspace screen.

    [ cards: measure, equipment ]  [ route result ]  [ hint ]
    [ the mode that is on, with its Cancel button ]
    [ one open panel: Layers, Plan (Route | Source) or Tools ]
    [ Rundown | Layers | Plan | Tools ]

It's all ONE vertical stack, so nothing can overlap: when a panel opens, what's above it moves up or steps aside.
This file is only how it looks. What each button does lives in WorkspaceARViewController.
*/

import UIKit

// MARK: - One button (a bar item or a panel tile): a symbol over a short label

final class IconButton: UIButton {
    enum Look { case bar, tile, wide, choice }              // wide = the main button of a panel, symbol beside the label. choice = opens a part of the panel

    var label: String { didSet { setNeedsUpdateConfiguration() } }
    var detail: String? { didSet { setNeedsUpdateConfiguration() } }     // a small line under the label
    var tint = UIColor.white { didSet { setNeedsUpdateConfiguration() } }
    var isOn = false { didSet { setNeedsUpdateConfiguration() } }        // its panel is open, or its mode is running
    var isBusy = false { didSet { setNeedsUpdateConfiguration() } }      // a spinner instead of the symbol
    private let symbol: String
    private let look: Look
    private let badge = UILabel()

    init(_ label: String, _ symbol: String, _ look: Look = .tile) {
        self.label = label
        self.symbol = symbol
        self.look = look
        super.init(frame: .zero)
        configuration = .plain()
        heightAnchor.constraint(greaterThanOrEqualToConstant: look == .wide ? 48 : look == .bar ? 56 : 64).isActive = true

        badge.font = .systemFont(ofSize: 11, weight: .bold)
        badge.textColor = .white
        badge.textAlignment = .center
        badge.layer.cornerRadius = 9
        badge.clipsToBounds = true
        badge.isHidden = true
        badge.layer.zPosition = 1                           // stays above the symbol
        badge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(badge)
        NSLayoutConstraint.activate([
            badge.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            badge.leadingAnchor.constraint(equalTo: centerXAnchor, constant: 8),
            badge.heightAnchor.constraint(equalToConstant: 18),
            badge.widthAnchor.constraint(greaterThanOrEqualToConstant: 18),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// A small count in the corner. nil = no badge.
    func setBadge(_ text: String?, _ color: UIColor = .systemOrange) {
        badge.text = text.map { " \($0) " }
        badge.backgroundColor = color
        badge.isHidden = text == nil
    }

    /// UIKit calls this whenever the button's state changes (pressed, disabled, or one of the values above)
    override func updateConfiguration() {
        var c = UIButton.Configuration.plain()
        c.title = label
        c.subtitle = detail
        c.image = UIImage(systemName: symbol)
        c.imagePlacement = look == .wide ? .leading : .top
        c.imagePadding = look == .wide ? 8 : 4
        c.titleAlignment = .center
        c.titleLineBreakMode = .byWordWrapping
        c.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        c.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 2, bottom: 6, trailing: 2)
        c.showsActivityIndicator = isBusy
        c.baseForegroundColor = .white
        if isEnabled {
            let tint = tint
            c.imageColorTransformer = UIConfigurationColorTransformer { _ in tint }
        }
        let traits = traitCollection, big = look == .wide || look == .choice, size: CGFloat = big ? 16 : 12
        let style: UIFont.TextStyle = big ? .headline : .caption1
        let centered = NSMutableParagraphStyle()            // for labels that wrap onto a second line
        centered.alignment = .center
        c.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
            var a = $0
            a.font = UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: size, weight: .semibold), compatibleWith: traits)
            a.merge(AttributeContainer([.paragraphStyle: centered]))
            return a
        }
        c.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
            var a = $0
            a.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12), compatibleWith: traits)
            a.foregroundColor = UIColor.lightGray
            a.merge(AttributeContainer([.paragraphStyle: centered]))
            return a
        }
        c.background.cornerRadius = 12
        let white = UIColor.white
        if isHighlighted { c.background.backgroundColor = white.withAlphaComponent(0.35) }
        else if isOn { c.background.backgroundColor = look == .bar ? white.withAlphaComponent(0.2) : .systemGreen }
        else if look == .wide { c.background.backgroundColor = RouteLayer.routeColor.withAlphaComponent(isEnabled ? 1 : 0.35) }
        else { c.background.backgroundColor = look == .bar ? .clear : white.withAlphaComponent(0.12) }
        configuration = c
        accessibilityTraits = isOn ? [.button, .selected] : isEnabled ? .button : [.button, .notEnabled]
    }
}

// MARK: - The whole bottom of the screen

final class WorkspaceDock: UIStackView {

    enum Panel { case layers, route, tools }

    /// What's waiting for a tap or a drag on the model right now
    struct Mode {
        var symbol: String
        var title: String
        var detail: String?
    }

    // The bar
    let rundownButton = IconButton("Rundown", "play.circle.fill", .bar)
    private let layersButton = IconButton("Layers", "square.3.layers.3d", .bar)
    private let routeButton = IconButton("Plan", "point.topleft.down.to.point.bottomright.curvepath", .bar)
    private let toolsButton = IconButton("Tools", "wrench.and.screwdriver", .bar)
    // Before the model is placed: only the two things that don't need it
    let earlyLabelsButton = IconButton("Labels", "checklist", .bar)
    let earlyWalkButton = IconButton("Walk inside", "figure.walk", .bar)
    // Plan panel: two parts. Route = a quick check of one path. Source = planning the whole job
    private let routeChoice = IconButton("Route", "point.topleft.down.to.point.bottomright.curvepath", .choice)
    let sourceButton = IconButton("Source", "shippingbox", .choice)
    let leadButton = IconButton("Lead", "person.wave.2", .choice)          // training: tell a teammate what to do (LeadPlayer.swift)
    // ...Route
    let pickButton = IconButton("Pick start and end", "flag", .wide)
    let drawButton = IconButton("Draw it myself", "hand.draw")
    let replayButton = IconButton("Show saved route", "play")                   // only once there's a route
    // ...Source. Only for a finished room with a job to learn from: otherwise Source opens the plans right away (PlanPlayer.swift)
    let plansButton = IconButton("Saved plans", "list.bullet", .wide)
    let lessonButton = IconButton("Turn into a training", "graduationcap", .wide)              // TrainingLibrary.swift
    // Tools panel
    let tagButton = IconButton("Add tag", "mappin.and.ellipse")
    let equipmentButton = IconButton("Equipment", "shippingbox")
    let measureButton = IconButton("Measure", "ruler")
    let lifeSizeButton = IconButton("Life size", "arrow.up.left.and.arrow.down.right")
    let labelsButton = IconButton("Labels", "checklist")
    let walkButton = IconButton("Walk inside", "figure.walk")
    let replaceButton = IconButton("Place again", "arrow.counterclockwise")

    /// The measure and equipment tools put their cards in here
    let cards = UIStackView()
    /// The color key, filled in by the screen when it has a survey
    let legendBox = UIView()

    // What to show. Change any of these and the stack works out the rest (refresh).
    var isPlaced = false { didSet { refresh() } }
    var hasSurvey = false { didSet { routeButton.isEnabled = hasSurvey } }
    /// There's a route already: a button shows it again
    var hasRoute = false { didSet { refresh() } }
    /// Off while a route is drawing itself
    var canReplay = true { didSet { replayButton.isEnabled = canReplay } }
    /// A finished plan: every button that would change it is gone
    var isClosed = false { didSet { toolsButton.setBadge(nil); refresh() } }
    /// A finished room with a saved job can be turned into a training
    var hasLesson = false { didSet { refresh() } }
    /// Saved job plans, so a finished room without a route still shows them
    var hasPlans = false { didSet { refresh() } }
    /// In a training there's only the training: no menus, just the words that say what to do
    var isTraining = false { didSet { refresh() } }
    var hasLegend = false { didSet { refresh() } }
    var hint: String? { didSet { hintLabel.text = hint; refresh() } }
    var routeResult: RouteResult? { didSet { showRoute(); refresh() } }
    var mode: Mode? { didSet { showMode(); refresh() } }
    var onCancelMode: (() -> Void)?
    private(set) var openPanel: Panel?
    var onAnyButton: (() -> Void)?
    var onSource: (() -> Void)?
    private enum Part { case route, source }
    private var openPart: Part?             // nil = the two buttons. Otherwise a card with only that part

    private let hintLabel = UILabel()
    private let routeRows = UIStackView()
    private lazy var hintBox = WorkspaceDock.card(hintLabel)
    private lazy var routeBox = WorkspaceDock.card(routeRows)
    private let status = PassThroughStack()
    private let modeSymbol = UIImageView()
    private let modeTitle = UILabel()
    private let modeDetail = UILabel()
    private lazy var modeBox = makeModeBox()
    private lazy var bar = WorkspaceDock.card(WorkspaceDock.row([rundownButton, layersButton, routeButton, toolsButton]), inset: 6)
    private lazy var earlyBar = WorkspaceDock.card(WorkspaceDock.row([earlyLabelsButton, earlyWalkButton]), inset: 6)

    private let keyButton = UIButton(type: .system)
    private let keyStrip = UIStackView()
    private var keyOpen = false
    private let layerRows = UIStackView()
    private lazy var layersPanel = PanelBox(content: layerRows)
    private lazy var routePanel = PanelBox(content: WorkspaceDock.column([
        choiceRow, routeHeader, sourceHeader, pickButton, shapeRow, plansButton, lessonButton]))
    private lazy var routeHeader = PlanCard.header("Route") { [weak self] in
        if self?.mode != nil { self?.onCancelMode?() }       // closed halfway through picking or drawing
        self?.show(nil)
    }
    private lazy var sourceHeader = PlanCard.header("Source") { [weak self] in self?.show(nil) }
    private lazy var choiceRow = WorkspaceDock.row([routeChoice, sourceButton, leadButton])
    private lazy var shapeRow = WorkspaceDock.row([drawButton, replayButton])
    private lazy var toolsPanel = PanelBox(content: WorkspaceDock.column([
        WorkspaceDock.row([tagButton, equipmentButton, measureButton, lifeSizeButton]),
        WorkspaceDock.row([labelsButton, walkButton, replaceButton, UIView()])]))

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = 8
        overrideUserInterfaceStyle = .dark
        maximumContentSizeCategory = .extraExtraExtraLarge       // bigger than this and four buttons don't fit side by side

        hintLabel.font = .preferredFont(forTextStyle: .subheadline)
        hintLabel.adjustsFontForContentSizeCategory = true
        hintLabel.textColor = .white
        hintLabel.textAlignment = .center
        hintLabel.numberOfLines = 0
        hintBox.isUserInteractionEnabled = false            // only text: touches go to the model
        routeRows.axis = .vertical
        routeRows.spacing = 8

        cards.axis = .vertical
        cards.spacing = 8
        status.axis = .vertical
        status.spacing = 8
        for view in [cards, routeBox, hintBox] { status.addArrangedSubview(view) }
        // With nothing in them these two should take no room. A weak wish, so any card wins over it.
        for stack in [cards, status] {
            let empty = stack.heightAnchor.constraint(equalToConstant: 0)
            empty.priority = .init(1)
            empty.isActive = true
        }

        for view in [status, modeBox, layersPanel, routePanel, toolsPanel, earlyBar, bar] { addArrangedSubview(view) }
        rundownButton.tint = .systemOrange
        for (button, panel) in [(layersButton, Panel.layers), (routeButton, .route), (toolsButton, .tools)] {
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.onAnyButton?()
                self.show(self.openPanel == panel ? nil : panel)
            }, for: .touchUpInside)
        }
        routeChoice.detail = "Quick dose check"
        sourceButton.detail = "Plan the job"
        leadButton.detail = "Train with a team"
        routeChoice.addAction(UIAction { [weak self] _ in self?.open(.route) }, for: .touchUpInside)
        sourceButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if self.hasLesson { self.open(.source) } else { self.onAnyButton?(); self.show(nil); self.onSource?() }
        }, for: .touchUpInside)
        routeButton.isEnabled = false
        refresh()
    }

    required init(coder: NSCoder) { fatalError("not used") }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        guard let superview else { return }
        for box in [layersPanel, routePanel, toolsPanel] {
            box.heightAnchor.constraint(lessThanOrEqualTo: superview.heightAnchor, multiplier: 0.45).isActive = true
        }
    }

    /// Empty gaps in the stack let touches through to the model
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self || hit === cards ? nil : hit
    }

    /// Every button except the panel openers: close the open panel (so the model is in view), then do its job
    /// `stays`: the panel stays open, to try something else right after (the Route card)
    func onTap(_ button: IconButton, stays: Bool = false, _ action: @escaping () -> Void) {
        button.addAction(UIAction { [weak self] _ in
            self?.onAnyButton?()
            if !stays { self?.show(nil) }
            action()
        }, for: .touchUpInside)
    }

    func show(_ panel: Panel?) {
        guard panel != openPanel else { return }
        openPanel = panel
        openPart = nil
        refresh()
        for box in [layersPanel, routePanel, toolsPanel] where !box.isHidden {
            box.alpha = 0
            UIView.animate(withDuration: 0.2, delay: 0, options: .allowUserInteraction) { box.alpha = 1 }
        }
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
    }

    /// The two buttons and the bar step aside, like when the saved plans open. The X or a tap on the model closes it
    private func open(_ part: Part) {
        openPart = part
        refresh()
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
    }

    private func refresh() {
        let panel = isPlaced ? openPanel : nil
        layersPanel.isHidden = panel != .layers
        routePanel.isHidden = panel != .route
        toolsPanel.isHidden = panel != .tools
        layersButton.isOn = panel == .layers
        routeButton.isOn = panel == .route
        toolsButton.isOn = panel == .tools
        bar.isHidden = !isPlaced || isTraining || (panel == .route && openPart != nil)
        earlyBar.isHidden = isPlaced || isTraining
        modeBox.isHidden = mode == nil                      // stays up even with a panel open: you can always see it and cancel it
        let onRoute = panel == .route && openPart == .route // the dose shows right above the Route card
        status.isHidden = panel != nil && !onRoute
        hintBox.isHidden = hint == nil || mode != nil || onRoute
        routeBox.isHidden = routeResult == nil || mode != nil
        keyButton.isHidden = !hasLegend
        keyStrip.isHidden = !hasLegend
        legendBox.isHidden = !(hasLegend && keyOpen)
        let route = openPart == .route, source = openPart == .source && hasLesson
        choiceRow.isHidden = route || source
        routeHeader.isHidden = !route
        sourceHeader.isHidden = !source
        routeChoice.isHidden = isClosed && !hasRoute
        pickButton.isHidden = !route || isClosed
        drawButton.isHidden = isClosed
        replayButton.isHidden = !hasRoute
        shapeRow.isHidden = !route || (isClosed && !hasRoute)
        plansButton.isHidden = !source
        lessonButton.isHidden = !source
        routeButton.isHidden = isClosed && !hasRoute && !hasPlans         // finished without one: nothing to show
        for view in [tagButton, equipmentButton, labelsButton, earlyLabelsButton] { view.isHidden = isClosed }
    }

    /// Dose, walk, how long they can stay. Where the numbers come from is one tap away.
    private func showRoute() {
        routeRows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let r = routeResult else { return }
        if let message = r.message { routeRows.addArrangedSubview(PlanCard.text(message)); return }
        let numbers = UIStackView(arrangedSubviews: r.numbers.map { n in
            let value = PlanCard.text(n.value, .title3, bold: true), name = PlanCard.text(n.name, .footnote, color: .lightGray)
            for l in [value, name] { l.textAlignment = .center }
            value.numberOfLines = 1; value.adjustsFontSizeToFitWidth = true; value.minimumScaleFactor = 0.6
            let s = UIStackView(arrangedSubviews: [value, name])
            s.axis = .vertical; s.spacing = 2
            s.isAccessibilityElement = true; s.accessibilityLabel = "\(n.name), \(n.value)"
            return s
        })
        numbers.distribution = .fillEqually
        numbers.spacing = 8
        routeRows.addArrangedSubview(numbers)
        if let warning = r.warning { routeRows.addArrangedSubview(PlanCard.text("⚠︎ " + warning, .footnote, color: .systemOrange)) }
        routeRows.addArrangedSubview(PlanCard.more("SIMULATED: there and back, 1 min at the end", [PlanCard.text(r.details, .footnote, color: .lightGray)]))
    }

    // MARK: Labels progress

    /// The words go on the Labels button, a short badge on Tools, so the progress shows with the panel closed
    func showLabels(_ text: String, badge: String?, color: UIColor) {
        for button in [labelsButton, earlyLabelsButton] { button.label = text }
        toolsButton.setBadge(badge, color)
        toolsButton.accessibilityValue = badge == nil ? nil : text
    }

    // MARK: Layers panel

    /// One switch per layer, two per row, then the color key
    func setLayers(_ layers: [(name: String, on: Bool)], onChange: @escaping (String, Bool) -> Void) {
        layerRows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        layerRows.axis = .vertical
        layerRows.spacing = 4
        layerRows.isLayoutMarginsRelativeArrangement = true
        layerRows.directionalLayoutMargins = .init(top: 0, leading: 4, bottom: 0, trailing: 4)      // or the panel clips the switches' edge
        let cells = layers.map { layer -> UIView in
            let title = UILabel()
            title.text = layer.name
            title.textColor = .white
            title.font = .preferredFont(forTextStyle: .subheadline)
            title.adjustsFontForContentSizeCategory = true
            title.adjustsFontSizeToFitWidth = true
            title.minimumScaleFactor = 0.7
            title.isAccessibilityElement = false            // the switch says the name
            let toggle = UISwitch()
            toggle.isOn = layer.on
            toggle.onTintColor = .systemGreen
            toggle.accessibilityLabel = layer.name
            toggle.setContentCompressionResistancePriority(.required, for: .horizontal)
            toggle.setContentHuggingPriority(.required, for: .horizontal)
            toggle.addAction(UIAction { [weak toggle] _ in if let toggle { onChange(layer.name, toggle.isOn) } }, for: .valueChanged)
            let cell = UIStackView(arrangedSubviews: [title, toggle])
            cell.spacing = 8
            cell.alignment = .center
            cell.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            return cell
        }
        for i in stride(from: 0, to: cells.count, by: 2) {
            let row = WorkspaceDock.row([cells[i], i + 1 < cells.count ? cells[i + 1] : UIView()])
            row.spacing = 24
            layerRows.addArrangedSubview(row)
        }
        styleKeyButton()
        keyButton.contentHorizontalAlignment = .leading
        keyButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        keyButton.addAction(UIAction { [weak self] _ in self?.toggleKey() }, for: .touchUpInside)
        keyStrip.spacing = 8
        keyStrip.alignment = .center
        layerRows.addArrangedSubview(keyStrip)
        layerRows.addArrangedSubview(keyButton)
        layerRows.addArrangedSubview(legendBox)
        refresh()
    }

    /// The floor colors at a glance, always there: lowest on the left, the highest reading on the right
    func fillKeyStrip(colors: [UIColor], highest: String) {
        keyStrip.arrangedSubviews.forEach { $0.removeFromSuperview() }
        func label(_ text: String) -> UILabel {
            let l = UILabel()
            l.text = text
            l.textColor = .white
            l.font = .preferredFont(forTextStyle: .footnote)
            l.adjustsFontForContentSizeCategory = true
            l.setContentHuggingPriority(.required, for: .horizontal)
            l.setContentCompressionResistancePriority(.required, for: .horizontal)
            return l
        }
        let bar = UIStackView(arrangedSubviews: colors.map { let v = UIView(); v.backgroundColor = $0; return v })
        bar.distribution = .fillEqually
        bar.layer.cornerRadius = 5
        bar.clipsToBounds = true
        bar.heightAnchor.constraint(equalToConstant: 10).isActive = true
        [label("Low"), bar, label("High")].forEach(keyStrip.addArrangedSubview)
        keyStrip.isAccessibilityElement = true
        keyStrip.accessibilityLabel = "Floor colors, green is low, red is high radiation. Highest reading \(highest) microsieverts per hour, simulated"
    }

    private func toggleKey() {
        keyOpen.toggle()
        styleKeyButton()
        refresh()
        superview?.layoutIfNeeded()
        layersPanel.scroll(to: keyOpen ? keyButton : nil)        // the key is long: bring its top into view
    }

    private func styleKeyButton() {
        var c = UIButton.Configuration.plain()
        c.title = "What the colors mean"
        c.image = UIImage(systemName: keyOpen ? "chevron.down" : "chevron.right")
        c.imagePadding = 8
        c.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .footnote)
        c.baseForegroundColor = .white
        c.contentInsets = .zero
        let traits = traitCollection
        c.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
            var a = $0; a.font = .preferredFont(forTextStyle: .subheadline, compatibleWith: traits); return a
        }
        keyButton.configuration = c
        keyButton.accessibilityValue = keyOpen ? "open" : "closed"
    }

    // MARK: The mode that is on

    private func showMode() {
        guard let mode else { return }
        modeSymbol.image = UIImage(systemName: mode.symbol)
        modeTitle.text = mode.title
        modeDetail.text = mode.detail
        modeDetail.isHidden = mode.detail == nil
    }

    private func makeModeBox() -> UIView {
        modeSymbol.tintColor = .systemGreen
        modeSymbol.contentMode = .scaleAspectFit
        modeSymbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
        modeSymbol.setContentHuggingPriority(.required, for: .horizontal)
        modeSymbol.setContentCompressionResistancePriority(.required, for: .horizontal)
        for (label, style) in [(modeTitle, UIFont.TextStyle.headline), (modeDetail, .footnote)] {
            label.font = .preferredFont(forTextStyle: style)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = .white
            label.numberOfLines = 0
        }
        var c = UIButton.Configuration.filled()
        c.title = "Cancel"
        c.baseBackgroundColor = .white
        c.baseForegroundColor = .black
        c.cornerStyle = .capsule
        let cancel = UIButton(configuration: c, primaryAction: UIAction { [weak self] _ in self?.onCancelMode?() })
        cancel.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        cancel.setContentHuggingPriority(.required, for: .horizontal)
        cancel.setContentCompressionResistancePriority(.required, for: .horizontal)
        let words = UIStackView(arrangedSubviews: [modeTitle, modeDetail])
        words.axis = .vertical
        words.spacing = 2
        let row = UIStackView(arrangedSubviews: [modeSymbol, words, cancel])
        row.spacing = 12
        row.alignment = .center
        let box = WorkspaceDock.card(row)
        box.layer.borderWidth = 2
        box.layer.borderColor = UIColor.systemGreen.cgColor
        return box
    }

    // MARK: Building blocks

    /// The dark see-through card everything sits on (same look as the rundown's card)
    fileprivate static func card(_ content: UIView, inset: CGFloat = 12) -> UIView {
        let box = UIView()
        box.backgroundColor = UIColor.black.withAlphaComponent(0.8)
        box.layer.cornerRadius = 18
        content.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: box.topAnchor, constant: inset),
            content.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: inset),
            content.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -inset),
            content.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -inset),
        ])
        return box
    }

    private static func row(_ views: [UIView]) -> UIStackView {
        let s = UIStackView(arrangedSubviews: views)
        s.spacing = 8
        s.distribution = .fillEqually
        return s
    }

    private static func column(_ views: [UIView]) -> UIStackView {
        let s = UIStackView(arrangedSubviews: views)
        s.axis = .vertical
        s.spacing = 8
        return s
    }
}

/// A stack whose empty parts don't catch touches
private final class PassThroughStack: UIStackView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

/// One panel: as tall as what's in it, but never more than 45% of the screen. Past that it scrolls, so the room stays in view.
private final class PanelBox: UIView {
    private let scroller = UIScrollView()

    init(content: UIView) {
        super.init(frame: .zero)
        let box = WorkspaceDock.card(scroller)
        box.translatesAutoresizingMaskIntoConstraints = false
        addSubview(box)
        content.translatesAutoresizingMaskIntoConstraints = false
        scroller.addSubview(content)
        scroller.alwaysBounceVertical = false
        scroller.indicatorStyle = .white
        let inside = scroller.contentLayoutGuide, frame = scroller.frameLayoutGuide
        let fit = frame.heightAnchor.constraint(equalTo: inside.heightAnchor)
        fit.priority = .init(700)                           // below a label's own 750, or a tall panel would squash its text instead of scrolling
        NSLayoutConstraint.activate([
            box.topAnchor.constraint(equalTo: topAnchor), box.bottomAnchor.constraint(equalTo: bottomAnchor),
            box.leadingAnchor.constraint(equalTo: leadingAnchor), box.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: inside.topAnchor), content.bottomAnchor.constraint(equalTo: inside.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: inside.leadingAnchor), content.trailingAnchor.constraint(equalTo: inside.trailingAnchor),
            content.widthAnchor.constraint(equalTo: frame.widthAnchor),
            fit,
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Scrolls so this view is at the top (nil = back to the start)
    func scroll(to view: UIView?) {
        let furthest = max(0, scroller.contentSize.height - scroller.bounds.height)
        let y = view.map { $0.convert($0.bounds, to: scroller).minY } ?? 0
        scroller.setContentOffset(CGPoint(x: 0, y: min(y, furthest)), animated: true)
        if view != nil { scroller.flashScrollIndicators() }
    }
}
