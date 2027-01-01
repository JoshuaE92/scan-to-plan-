/*
Scan-to-Plan addition.

The rundown on screen: a small card that says one point at a time out loud, while the thing it's about lights up on
the model. What it says is worked out in RoomFacts.swift (Rundown); this file is only the card, the voice and the glow.
The voice is the iPhone's own (AVSpeechSynthesizer), so it works offline. No AI.

It moves on by itself when it finishes a sentence, except when it's waiting for you to confirm an object.
With the sound off it waits for Next.
*/

import AVFoundation
import os
import RealityKit
import RoomPlan
import UIKit

// MARK: - The voice

/// Says one sentence at a time, and makes sure it's really being said.
/// - The first use is slow: iOS has to find the voice and load its speech engine. prepare() does that in the background once
///   the camera is up, by making a word into sound without playing it.
/// - Taking over the sound is slow too, so that's also off the main thread. A sentence asked for meanwhile waits its turn.
/// - If a sentence doesn't start, it tries once more with a fresh speaker and the iPhone's default voice.
/// - If that fails too it says so (onFail), so the card can tell you instead of sitting there silent.
/// Note: Xcode's log shows "Unable to list voice folder" and "Query for ...Voice failed" even when all is well. That's iOS
/// looking for optional voices to download. This class's own lines are under the category "Voice".
final class Narrator: NSObject, AVSpeechSynthesizerDelegate {
    /// Who's talking. Each gets their own voice from the ones this iPhone has, the nicest first. The team never gets Poppy's
    enum Cast: String, CaseIterable {
        case poppy, enrico, leona, richard
        var wanted: [String] {
            switch self {
            case .poppy: return []                       // bestVoice()
            case .enrico: return ["Evan", "Tom", "Daniel", "Reed", "Eddy"]
            case .leona: return ["Zoe", "Allison", "Karen", "Moira", "Shelley"]
            case .richard: return ["Nathan", "Oliver", "Rishi", "Lee", "Rocko", "Fred"]
            }
        }
        /// Also told apart by how they talk: Enrico steady, Leona a bit brighter, Richard low and in a hurry
        var pitch: Float { self == .leona ? 1.08 : self == .richard ? 0.88 : 1 }
        var speed: Float { self == .richard ? 1.08 : self == .leona ? 1.02 : 1 }
    }

    static let shared = Narrator()                       // one for the whole app, so a second rundown doesn't start from nothing

    var onFinish: (() -> Void)?
    var onFail: (() -> Void)?
    var onWord: ((String) -> Void)?                      // each word, as it's being said

    private let log = Logger(subsystem: "ScanToPlan", category: "Voice")
    private let work = DispatchQueue(label: "voice", qos: .userInitiated)      // one job at a time, in order
    private var speaker: AVSpeechSynthesizer?
    private var english: AVSpeechSynthesisVoice?         // nil = the iPhone's default voice
    private var preparing = false
    private var engineReady = false, soundReady = false
    private var waiting: (text: String, who: Cast)?      // asked for before both were ready
    private var later: [(text: String, who: Cast)] = []  // they take turns
    private var team: [Cast: AVSpeechSynthesisVoice] = [:], who = Cast.poppy
    private var isActive = false                         // between begin() and end()
    private var isPaused = false                         // someone is using the microphone
    private var current: AVSpeechUtterance?
    private var startedAt: Date?
    private var attempt = 0                              // 0 = normal, 1 = fresh speaker + same voice, 2 = default voice
    private var lastWord: Double?

    /// 0...1 while you hear it, nil when it's quiet. The voice doesn't tell how loud it is, so this follows the words: strong as one starts, then fading
    var loudness: Float? {
        guard current != nil, startedAt != nil else { return nil }
        let now = CACurrentMediaTime(), flutter = Float(0.5 + 0.5 * sin(now * 23))
        guard let lastWord else { return 0.3 + 0.5 * flutter }                 // not every voice tells its words
        return min(1, exp(-Float(now - lastWord) * 4) + 0.35 * flutter)
    }

    /// A better voice you downloaded in Settings, or else the one every iPhone has (which sounds like a machine)
    private static func bestVoice() -> AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-US" && $0.quality != .default }.max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: "en-US")
            ?? AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix("en") }
    }

    private static func pickTeam(not poppy: AVSpeechSynthesisVoice?) -> [Cast: AVSpeechSynthesisVoice] {
        let all = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") }
        var used = Set([poppy?.identifier].compactMap { $0 }), found: [Cast: AVSpeechSynthesisVoice] = [:]
        for who in Cast.allCases where who != .poppy {
            let fits = who.wanted.compactMap { name in all.filter { $0.name.hasPrefix(name) && !used.contains($0.identifier) }.max { $0.quality.rawValue < $1.quality.rawValue } }
            guard let voice = fits.first(where: { $0.quality != .default }) ?? fits.first else { continue }      // none: Poppy's voice, higher or lower
            found[who] = voice; used.insert(voice.identifier)
        }
        return found
    }

    override private init() {
        super.init()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(wokeUp), name: UIApplication.didBecomeActiveNotification, object: nil)
        nc.addObserver(self, selector: #selector(wokeUp), name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        nc.addObserver(self, selector: #selector(interrupted(_:)), name: AVAudioSession.interruptionNotification, object: nil)
    }

    @objc private func wokeUp() {
        DispatchQueue.main.async {
            guard self.isActive, !self.isPaused else { return }
            // Locking the phone or a media reset can leave the audio session inactive and the old speaker wedged
            self.sayAgainLater()
            self.speaker?.stopSpeaking(at: .immediate)
            self.use(AVSpeechSynthesizer())
            self.begin()
        }
    }

    /// The line that was cut off is said again at the next begin(): the Rundown only moves on when a sentence ends
    private func sayAgainLater() {
        if let cut = current, waiting == nil { waiting = (cut.speechString, who) }
        current = nil; later = []; soundReady = false
    }

    @objc private func interrupted(_ note: Notification) {
        let raw = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
        let type = raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:))
        DispatchQueue.main.async {
            if type == .began {
                self.sayAgainLater()
                self.speaker?.stopSpeaking(at: .immediate)
            } else if type == .ended {
                self.wokeUp()
            }
        }
    }

    func prepare() {
        guard !engineReady, !preparing else { return }
        preparing = true
        let began = Date()
        work.async {
            let voice = Self.bestVoice(), team = Self.pickTeam(not: voice)
            let new = AVSpeechSynthesizer()
            let word = AVSpeechUtterance(string: "Ready")
            word.voice = voice
            let done = DispatchSemaphore(value: 0)
            new.write(word) { buffer in                  // into memory, not the loudspeaker. An empty piece means the end
                if ((buffer as? AVAudioPCMBuffer)?.frameLength ?? 0) == 0 { done.signal() }
            }
            let ok = done.wait(timeout: .now() + 8) == .success
            DispatchQueue.main.async {
                self.english = voice; self.team = team
                self.log.info("Team: \(team.map { "\($0.key.rawValue) = \($0.value.name)" }.sorted().joined(separator: ", "), privacy: .public)")
                self.log.info("Ready after \(Date().timeIntervalSince(began), format: .fixed(precision: 1)) s, warm-up \(ok ? "worked" : "timed out", privacy: .public), voice \(voice?.identifier ?? "default", privacy: .public)")
                if self.speaker == nil, ok { self.use(new) }
                self.engineReady = true
                self.sayWaiting()
            }
        }
    }

    private func use(_ new: AVSpeechSynthesizer) {
        speaker?.delegate = nil
        speaker = new
        new.delegate = self
    }

    /// Takes over the sound. .playback: you hear it even with the ring switch on silent. Other audio gets quieter meanwhile.
    func begin() {
        prepare()
        isActive = true
        isPaused = false
        soundReady = false
        let needsTeam = team.isEmpty, poppy = english
        work.async {
            do {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
                try AVAudioSession.sharedInstance().setActive(true)
            } catch { self.log.error("Audio session: \(error.localizedDescription, privacy: .public)") }
            let missingVoices = needsTeam ? Self.pickTeam(not: poppy) : nil
            DispatchQueue.main.async {
                if let missingVoices, self.team.isEmpty, !missingVoices.isEmpty { self.team = missingVoices }
                self.soundReady = !self.isPaused
                self.sayWaiting()
            }
        }
    }

    /// Quiet, and the sound is free for the microphone. What's added meanwhile waits for the next begin()
    func pause(then go: @escaping () -> Void) {
        stop()
        isPaused = true; soundReady = false
        work.async { DispatchQueue.main.async(execute: go) }                 // after any begin() that was still on its way
    }

    func end() {
        stop()
        isActive = false
        isPaused = false
        onFinish = nil
        onFail = nil
        onWord = nil
        work.async {
            do { try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
            catch { self.log.error("Audio session off: \(error.localizedDescription, privacy: .public)") }
        }
    }

    var isTalking: Bool { current != nil || waiting != nil || !later.isEmpty }

    /// After whoever is talking now
    func add(_ text: String, as who: Cast) {
        if current == nil, waiting == nil { say(text, as: who) } else { later.append((text, who)) }
    }

    func say(_ text: String, as who: Cast = .poppy) {
        stop()
        waiting = (text, who)
        sayWaiting()
        // Still waiting after 10 seconds? Go on without the preparation.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.waiting?.text == text, !self.isPaused else { return }
            self.log.error("Preparation is taking too long, speaking without it")
            self.engineReady = true
            self.soundReady = true
            self.sayWaiting()
        }
    }

    private func sayWaiting() {
        guard engineReady, soundReady, let next = waiting else { return }
        waiting = nil
        who = next.who
        speak(next.text, attempt: 0)
    }

    func stop() {
        waiting = nil; later = []
        guard current != nil else { return }             // (asking the speaker "isSpeaking" is slow the first time)
        current = nil                                    // so the callbacks below ignore the one that was cut off
        speaker?.stopSpeaking(at: .immediate)
    }

    private func speak(_ text: String, attempt: Int) {
        if speaker == nil { use(AVSpeechSynthesizer()) }
        let u = AVSpeechUtterance(string: text)
        // Keep the teammate's voice on the first retry (a fresh speaker after lock/unlock usually fixes it); only drop to default as a last resort
        if attempt < 2 { u.voice = team[who] ?? english }
        u.pitchMultiplier = who.pitch
        u.rate = AVSpeechUtteranceDefaultSpeechRate * who.speed
        current = u
        startedAt = nil
        lastWord = nil
        self.attempt = attempt
        speaker?.speak(u)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            // Then half a second more: if the app itself was busy, "it started" may be just behind this in line
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                guard let self, self.current === u, self.startedAt == nil else { return }
                self.failed(u, "didn't start in time")
            }
        }
    }

    private func failed(_ u: AVSpeechUtterance, _ why: String) {
        log.error("Speech \(why, privacy: .public). Attempt \(self.attempt + 1) failed.")
        current = nil
        speaker?.stopSpeaking(at: .immediate)
        use(AVSpeechSynthesizer())
        if attempt >= 2 { later = []; onFail?() }
        else if attempt == 0 {
            // Re-activate the audio session once before retrying with the same cast voice
            soundReady = false
            waiting = (u.speechString, who)
            work.async {
                do {
                    try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
                    try AVAudioSession.sharedInstance().setActive(true)
                } catch { self.log.error("Audio session: \(error.localizedDescription, privacy: .public)") }
                DispatchQueue.main.async {
                    self.soundReady = !self.isPaused
                    guard self.soundReady, let next = self.waiting else { return }
                    self.waiting = nil; self.who = next.who
                    self.speak(next.text, attempt: 1)
                }
            }
        } else { speak(u.speechString, attempt: 2) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard self.current === utterance else { return }
            self.current = nil; self.later = []          // or the queue behind it looks like someone is still talking
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard self.current === utterance else { return }
            self.startedAt = Date()
            self.log.info("Speaking")
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard self.current === utterance else { return }
            self.lastWord = CACurrentMediaTime()
            if let r = Range(range, in: utterance.speechString) { self.onWord?(String(utterance.speechString[r])) }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard self.current === utterance else { return }
            // A whole sentence "finished" in a blink was never spoken
            let took = self.startedAt.map { Date().timeIntervalSince($0) } ?? 0
            if took < 0.3, utterance.speechString.count > 20 { self.failed(utterance, "ended at once"); return }
            self.current = nil
            if self.later.isEmpty { self.onFinish?() } else { self.waiting = self.later.removeFirst(); self.sayWaiting() }
        }
    }
}

// MARK: - The card

final class RundownCard: UIView {

    enum Answer { case keep, rename, reject }

    var onShow: ((RundownStep) -> Void)?                 // light this up
    var onAnswer: ((Answer, String) -> Void)?            // the object id it's about
    var onDetails: (() -> Void)?
    var onClose: (() -> Void)?
    var onAskMore: (() -> Void)?                         // an answer: back to the questions
    var photo: ((String) -> UIImage?)?
    var canAnswer = true                                 // false = a finished plan: it tells you, but doesn't ask
    var suggestion: ((String) -> Bool)?                  // is there a suggested name to keep or reject?

    private let question: String?                        // set = this is the answer to it, not the Rundown
    private var steps: [RundownStep]
    private var index = 0
    private var spoken = 0                               // counts every start and stop, so a late "finished" can tell it's out of date
    private static let mutedKey = "rundownMuted"
    private var muted = UserDefaults.standard.bool(forKey: RundownCard.mutedKey)

    private let counter = UILabel()
    private let asked = UILabel()                        // the question, over its answer
    private let sentence = UILabel()
    private let picture = UIImageView()
    private lazy var soundButton = icon("speaker.wave.2.fill", "Sound") { [weak self] in self?.toggleSound() }
    private lazy var keepButton = pill("Keep", .systemGreen) { [weak self] in self?.answer(.keep) }
    private lazy var renameButton = pill("Rename", .systemBlue) { [weak self] in self?.answer(.rename) }
    private lazy var rejectButton = pill("Reject", .systemRed) { [weak self] in self?.answer(.reject) }
    private lazy var backButton = pill("Back", .darkGray) { [weak self] in self?.go(-1) }
    private lazy var planButton = pill("Your plan", .darkGray) { [weak self] in self?.skipToPlan() }
    private lazy var askButton = pill("Ask more", .darkGray) { [weak self] in self?.onAskMore?() }
    private lazy var nextButton = pill("Next", .darkGray) { [weak self] in self?.go(1) }
    private lazy var answers = UIStackView(arrangedSubviews: [rejectButton, renameButton, keepButton])

    init(steps: [RundownStep], question: String? = nil) {
        self.steps = steps
        self.question = question
        super.init(frame: .zero)
        maximumContentSizeCategory = .accessibilityMedium       // as PlanCard: bigger, and a long answer runs into the title
        backgroundColor = UIColor.black.withAlphaComponent(0.8)
        layer.cornerRadius = 18

        counter.font = .systemFont(ofSize: 13, weight: .semibold)
        counter.textColor = UIColor.white.withAlphaComponent(0.7)
        counter.numberOfLines = 0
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
        // The gap gives way first, then the counter wraps. Without this order a long counter sends Auto Layout round in circles, and the app freezes
        let gap = UIView()
        gap.setContentHuggingPriority(.init(1), for: .horizontal)
        counter.setContentHuggingPriority(.required, for: .horizontal)
        counter.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        details.setContentCompressionResistancePriority(.required, for: .horizontal)
        asked.text = question
        asked.isHidden = question == nil
        asked.font = .preferredFont(forTextStyle: .headline)
        asked.adjustsFontForContentSizeCategory = true
        asked.textColor = .white
        asked.numberOfLines = 0
        let top = UIStackView(arrangedSubviews: [counter, gap, details, soundButton, icon("xmark", "Close") { [weak self] in self?.onClose?() }])
        top.spacing = 14
        top.alignment = .center
        let middle = UIStackView(arrangedSubviews: [picture, sentence])
        middle.spacing = 12
        middle.alignment = .center
        let bottom = UIStackView(arrangedSubviews: [backButton, planButton, askButton, nextButton])
        for row in [answers, bottom] { row.spacing = 8; row.distribution = .fillEqually }

        let stack = UIStackView(arrangedSubviews: [top, asked, middle, answers, bottom])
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
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: - Running it

    func start() {
        let voice = Narrator.shared
        voice.onFinish = { [weak self] in self?.sentenceEnded() }
        voice.onFail = { [weak self] in
            guard let self else { return }
            self.counter.text = self.place + "\nNo voice. Tap Next."
        }
        voice.begin()
        show()
    }

    func stop() {
        Narrator.shared.end()
    }

    /// After an answer: this point now says what was decided, then it moves on
    func answered(_ text: String, stillAsking: Bool) {
        steps[index].text = text
        if !stillAsking { steps[index].asksAbout = nil }
        show()
    }

    /// "The room · 2 of 4": counted within its own part, so you can tell which one you're hearing
    private var place: String {
        if question != nil { return steps.count > 1 ? "\(index + 1) of \(steps.count)" : "Your question" }
        let part = steps[index].part
        return "\(part.rawValue) · \(steps[...index].filter { $0.part == part }.count) of \(steps.filter { $0.part == part }.count)"
    }

    /// The route was planned again while this was open: what's left about the plan is about the new one.
    /// What you're hearing right now stays.
    func replacePlan(_ new: [RundownStep]) {
        guard question == nil, !new.isEmpty else { return }
        let keep = steps[index].part == .plan ? Array(steps[...index]) : steps.filter { $0.part == .room }
        var fresh = new
        fresh[0].text = fresh[0].text.replacingOccurrences(of: "This is the route.", with: "This is the new route, planned around the marked areas.")
        steps = keep + fresh
        counter.text = place
        planButton.isHidden = steps[index].part == .plan
        nextButton.configuration?.title = isAsking(steps[index]) ? "Skip" : "Next"
    }

    /// You know the room already and only want to hear about the route
    private func skipToPlan() {
        guard let i = steps.firstIndex(where: { $0.part == .plan }) else { return }
        index = i
        show()
    }

    private func isAsking(_ step: RundownStep) -> Bool { canAnswer && step.asksAbout != nil }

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
        counter.text = place
        askButton.isHidden = question == nil || index < steps.count - 1
        planButton.isHidden = question != nil || step.part == .plan || !steps.contains { $0.part == .plan }
        sentence.text = step.text.unbrokenUnits
        picture.image = step.asksAbout.flatMap { photo?($0) }
        picture.isHidden = picture.image == nil
        answers.isHidden = !isAsking(step)
        let suggested = step.asksAbout.map { suggestion?($0) ?? false } ?? false
        keepButton.isHidden = !suggested
        rejectButton.isHidden = !suggested
        renameButton.configuration?.title = suggested ? "Rename" : "Name it"
        backButton.isHidden = index == 0
        nextButton.configuration?.title = index == steps.count - 1 ? "Done" : isAsking(step) ? "Skip" : "Next"
        soundButton.configuration?.image = UIImage(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
        onShow?(step)
        talk(step.spoken)
    }

    // MARK: - Voice

    private func talk(_ text: String) {
        stopTalking()                                    // also counts, see `spoken`
        guard !muted else { return }
        Narrator.shared.say(text)
    }

    private func stopTalking() {
        spoken += 1
        Narrator.shared.stop()
    }

    private func toggleSound() {
        muted.toggle()
        UserDefaults.standard.set(muted, forKey: Self.mutedKey)
        soundButton.configuration?.image = UIImage(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
        if muted { stopTalking() } else { talk(steps[index].spoken) }
    }

    private func sentenceEnded() {
        // A short pause, then on to the next point, unless something changed or it's waiting for an answer
        let ended = spoken
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.spoken == ended, self.superview != nil,
                  !self.isAsking(self.steps[self.index]), self.index < self.steps.count - 1 else { return }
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
        func light(_ p: SIMD2<Float>) {
            root.addChild(beam(at: p, from: floorY))
            let disc = ModelEntity(mesh: .generateBox(size: SIMD3(0.8, 0.02, 0.8), cornerRadius: 0.4), materials: [glow(0.7)])
            disc.position = SIMD3(p.x, floorY + 0.075, p.y)
            RoomModelBuilder.setDrawOrder(disc, 96)          // after the heat map and the red areas, or they'd show through it as you move
            root.addChild(disc)
        }
        switch target {
        case .none, .route: return nil                   // the route draws itself instead
        case .spot(let p): light(p)
        case .spots(let all): all.forEach(light)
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
