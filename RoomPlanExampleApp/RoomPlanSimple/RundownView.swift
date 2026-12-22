/*
Scan-to-Plan addition.

The rundown on screen: a small card that says one point at a time out loud, while the thing it's about lights up on
the model. What it says is worked out in RoomFacts.swift (Rundown); this file is only the card, the voice and the glow.
The voice is the iPhone's own (AVSpeechSynthesizer), so it works offline. No AI.

It moves on by itself when it finishes a sentence, except when it's waiting for you to confirm an object.
With the sound off it waits for Next.
*/

import AVFoundation
import RealityKit
import RoomPlan
import UIKit

final class RundownCard: UIView, AVSpeechSynthesizerDelegate {

    enum Answer { case keep, rename, reject }

    var onShow: ((RundownStep) -> Void)?                 // light this up
    var onAnswer: ((Answer, String) -> Void)?            // the object id it's about
    var onDetails: (() -> Void)?
    var onClose: (() -> Void)?
    var photo: ((String) -> UIImage?)?
    var suggestion: ((String) -> Bool)?                  // is there a suggested name to keep or reject?

    private var steps: [RundownStep]
    private var index = 0
    private let voice = AVSpeechSynthesizer()
    private var speaking: AVSpeechUtterance?
    private static let mutedKey = "rundownMuted"
    private var muted = UserDefaults.standard.bool(forKey: RundownCard.mutedKey)

    private let counter = UILabel()
    private let sentence = UILabel()
    private let picture = UIImageView()
    private lazy var soundButton = icon("speaker.wave.2.fill", "Sound") { [weak self] in self?.toggleSound() }
    private lazy var keepButton = pill("Keep", .systemGreen) { [weak self] in self?.answer(.keep) }
    private lazy var renameButton = pill("Rename", .systemBlue) { [weak self] in self?.answer(.rename) }
    private lazy var rejectButton = pill("Reject", .systemRed) { [weak self] in self?.answer(.reject) }
    private lazy var backButton = pill("Back", .darkGray) { [weak self] in self?.go(-1) }
    private lazy var nextButton = pill("Next", .darkGray) { [weak self] in self?.go(1) }
    private lazy var answers = UIStackView(arrangedSubviews: [rejectButton, renameButton, keepButton])

    init(steps: [RundownStep]) {
        self.steps = steps
        super.init(frame: .zero)
        backgroundColor = UIColor.black.withAlphaComponent(0.8)
        layer.cornerRadius = 18

        counter.font = .systemFont(ofSize: 13, weight: .semibold)
        counter.textColor = UIColor.white.withAlphaComponent(0.7)
        sentence.font = .preferredFont(forTextStyle: .body)
        sentence.adjustsFontForContentSizeCategory = true
        sentence.textColor = .white
        sentence.numberOfLines = 0
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        picture.layer.cornerRadius = 10

        var plain = UIButton.Configuration.plain()
        plain.title = "All details"
        plain.baseForegroundColor = .white
        plain.contentInsets = .zero
        let details = UIButton(configuration: plain, primaryAction: UIAction { [weak self] _ in self?.stopTalking(); self?.onDetails?() })
        let top = UIStackView(arrangedSubviews: [counter, UIView(), details, soundButton, icon("xmark", "Close") { [weak self] in self?.onClose?() }])
        top.spacing = 14
        top.alignment = .center
        let middle = UIStackView(arrangedSubviews: [picture, sentence])
        middle.spacing = 12
        middle.alignment = .center
        let bottom = UIStackView(arrangedSubviews: [backButton, nextButton])
        for row in [answers, bottom] { row.spacing = 8; row.distribution = .fillEqually }

        let stack = UIStackView(arrangedSubviews: [top, middle, answers, bottom])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            picture.widthAnchor.constraint(equalToConstant: 110),
            picture.heightAnchor.constraint(equalToConstant: 110),
        ])
        voice.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: - Running it

    func start() {
        // .playback: you hear it even with the ring switch on silent. Other audio gets quieter meanwhile.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
        show()
    }

    func stop() {
        stopTalking()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// After an answer: this point now says what was decided, then it moves on
    func answered(_ text: String, stillAsking: Bool) {
        steps[index].text = text
        if !stillAsking { steps[index].asksAbout = nil }
        show()
    }

    private func go(_ by: Int) {
        if index + by >= steps.count { onClose?(); return }
        index = max(0, index + by)
        show()
    }

    private func answer(_ a: Answer) {
        guard let id = steps[index].asksAbout else { return }
        stopTalking()
        onAnswer?(a, id)
    }

    private func show() {
        let step = steps[index]
        counter.text = "\(index + 1) of \(steps.count)"
        sentence.text = step.text
        picture.image = step.asksAbout.flatMap { photo?($0) }
        picture.isHidden = picture.image == nil
        answers.isHidden = step.asksAbout == nil
        let suggested = step.asksAbout.map { suggestion?($0) ?? false } ?? false
        keepButton.isHidden = !suggested
        rejectButton.isHidden = !suggested
        renameButton.configuration?.title = suggested ? "Rename" : "Name it"
        backButton.isHidden = index == 0
        nextButton.configuration?.title = index == steps.count - 1 ? "Done" : step.asksAbout == nil ? "Next" : "Skip"
        soundButton.configuration?.image = UIImage(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
        onShow?(step)
        talk(step.spoken)
    }

    // MARK: - Voice

    private func talk(_ text: String) {
        stopTalking()
        guard !muted else { return }
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "en-US")
        speaking = u
        voice.speak(u)
    }

    private func stopTalking() {
        speaking = nil                                   // so the "finished" call below ignores the one we cut off
        voice.stopSpeaking(at: .immediate)
    }

    private func toggleSound() {
        muted.toggle()
        UserDefaults.standard.set(muted, forKey: Self.mutedKey)
        soundButton.configuration?.image = UIImage(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
        if muted { stopTalking() } else { talk(steps[index].spoken) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        // A short pause, then on to the next point, unless something changed or it's waiting for an answer
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.speaking === utterance, self.steps[self.index].asksAbout == nil, self.index < self.steps.count - 1 else { return }
            self.go(1)
        }
    }

    // MARK: - Buttons

    private func pill(_ title: String, _ color: UIColor, _ action: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.filled()
        c.title = title
        c.baseBackgroundColor = color
        c.baseForegroundColor = .white
        c.cornerStyle = .capsule
        let b = UIButton(configuration: c, primaryAction: UIAction { _ in action() })
        b.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return b
    }

    private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.plain()
        c.image = UIImage(systemName: name)
        c.baseForegroundColor = .white
        c.contentInsets = .zero
        let b = UIButton(configuration: c, primaryAction: UIAction { _ in action() })
        b.accessibilityLabel = label
        b.widthAnchor.constraint(equalToConstant: 44).isActive = true
        b.heightAnchor.constraint(equalToConstant: 44).isActive = true
        return b
    }
}

/// The blue glow on whatever the rundown is talking about. Blue isn't used by the heat map, the tags or the route.
enum RundownHighlight {
    static let name = "RundownHighlight"
    private static let color = UIColor(red: 0.0, green: 0.55, blue: 1.0, alpha: 1)

    static func make(_ target: RundownStep.Target, room: CapturedRoom, floorY: Float) -> Entity? {
        let root = Entity()
        root.name = name
        switch target {
        case .none, .route: return nil                   // the route draws itself instead
        case .spot(let p):
            root.addChild(beam(at: p, from: floorY))
            let disc = ModelEntity(mesh: .generateBox(size: SIMD3(0.8, 0.02, 0.8), cornerRadius: 0.4), materials: [glow(0.7)])
            disc.position = SIMD3(p.x, floorY + 0.06, p.y)
            root.addChild(disc)
        case .objects(let ids):
            for object in room.objects where ids.contains(object.identifier.uuidString) {
                let box = ModelEntity(mesh: .generateBox(size: object.dimensions + SIMD3(repeating: 0.08)), materials: [glow(0.6)])
                box.transform = Transform(matrix: object.transform)
                root.addChild(box)
                // One object gets a beam too, so it can be found behind a wall. Twenty beams would be a forest.
                let c = object.transform.columns.3
                if ids.count == 1 { root.addChild(beam(at: SIMD2(c.x, c.z), from: c.y + object.dimensions.y / 2)) }
            }
        }
        return root
    }

    /// Called every frame: each glowing piece slowly swells and shrinks around its own middle
    static func pulse(_ root: Entity, time: Double) {
        let size = Float(1.06 + 0.06 * sin(time * 4))
        for piece in root.children { piece.scale = SIMD3(repeating: size) }
    }

    private static func beam(at p: SIMD2<Float>, from y: Float) -> Entity {
        let height: Float = 3
        let e = ModelEntity(mesh: .generateBox(size: SIMD3(0.08, height, 0.08)), materials: [glow(0.85)])
        e.position = SIMD3(p.x, y + height / 2, p.y)
        return e
    }

    private static func glow(_ opacity: Float) -> UnlitMaterial {
        var m = UnlitMaterial(color: color)
        m.blending = .transparent(opacity: .init(floatLiteral: opacity))
        return m
    }
}
