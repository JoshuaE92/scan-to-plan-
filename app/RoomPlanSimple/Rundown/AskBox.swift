/*
AskBox.swift
Ask Poppy in your own words: a text field and a microphone, at the top of the question card.
  VoiceListener = your voice -> text, on this iPhone only. If the iPhone can't do that by itself, there's no voice: the sound never leaves the phone
  AskBox        = shows the words as you say them, and sends the question when you stop talking.
                  With `wide` the microphone is a wide button instead
What happens with the question: WorkspaceARViewController.askInWords.
*/
import AVFoundation
import Speech
import UIKit

final class VoiceListener {
    enum Problem: LocalizedError {
        case notAllowed, notHere, failed, noSpeechModel, nothingHeard
        var errorDescription: String? {
            switch self {
            case .notAllowed: return "To ask out loud, allow Microphone and Speech Recognition for this app in the iPhone's Settings."
            case .notHere: return "This iPhone can't turn speech into text by itself. Type your question."
            case .failed: return "The microphone didn't work. Try again, or type your question."
            case .noSpeechModel:
                #if targetEnvironment(simulator)
                return "Voice doesn't work in the iPhone simulator. Type it here, or use a real iPhone."
                #else
                return "This iPhone couldn't start turning speech into text. Try again, or type it."
                #endif
            case .nothingHeard: return "I didn't hear anything. Tap the microphone and try again."
            }
        }
    }

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var quiet: Timer?
    private var text = "", before = ""      // `before`: what you said ahead of a long pause
    private var done: ((Result<String, Problem>) -> Void)?

    static func isAllowed() async -> Bool {
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    /// On the main thread. `heard` gets the words so far. It's done after a short silence, or when you call `finish`
    func start(names: [String], heard: @escaping (String) -> Void, done: @escaping (Result<String, Problem>) -> Void) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else { done(.failure(.notHere)); return }
        self.done = done
        text = ""; before = ""
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.contextualStrings = Array(names.prefix(60)) + ["glovebox", "gas cylinder", "microsieverts", "hazard", "dose"]
        self.request = request
        do {
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try AVAudioSession.sharedInstance().setActive(true)
            let input = engine.inputNode, format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { end(.failure(.failed)); return }       // no microphone: installTap would crash
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
            engine.prepare()
            try engine.start()
        } catch { end(.failure(.failed)); return }
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.request === request else { return }                    // an old one
                if let result {
                    let new = result.bestTranscription.formattedString, old = String(self.text.dropFirst(self.before.count))
                    // After a pause the iPhone may start again from nothing. Keep what came before
                    if old.count > 10, new.count < old.count / 2 { self.before = self.text + " " }
                    if !new.isEmpty { self.text = self.before + new }
                    heard(self.text)
                    self.wait(1.4)
                    if result.isFinal { self.finish() }
                } else if let error { print("⚠️ Speech: \(error)")
                    // It never started: that isn't "you said nothing"
                    if self.text.isEmpty, (error as NSError).domain == "kLSRErrorDomain" { self.end(.failure(.noSpeechModel)) } else { self.finish() }
                }
            }
        }
        wait(6)                                             // nobody says anything
    }

    private func wait(_ seconds: TimeInterval) {
        quiet?.invalidate()
        quiet = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in self?.finish() }
    }

    func finish() { end(text.isEmpty ? .failure(.nothingHeard) : .success(text)) }

    func cancel() { done = nil; end(.failure(.nothingHeard)) }

    private func end(_ result: Result<String, Problem>) {
        guard request != nil else { return }
        quiet?.invalidate()
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        request = nil
        task?.cancel()
        task = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let tell = done
        done = nil
        tell?(result)
    }
}

final class AskBox: UIStackView {
    var names: () -> [String] = { [] }                      // words it's likely to hear

    private let field = UITextField()
    private let status = PlanCard.text("", .footnote, color: .lightGray)
    private var mic: UIButton!
    private let listener = VoiceListener()
    private let ask: (String) -> Void
    var beforeListening: ((@escaping () -> Void) -> Void)?  // stop talking first, then call it
    var afterListening: (() -> Void)?
    private(set) var wasTalked = false                      // the last question came in by voice

    private var isListening = false { didSet { showMic() } }
    var isBusy: Bool { isListening || field.isFirstResponder }      // you're talking or typing
    private var isClosed = false
    private var talkButton: UIButton?

    init(placeholder: String = "Ask in your own words", wide: Bool = false, ask: @escaping (String) -> Void) {
        self.ask = ask
        super.init(frame: .zero)
        axis = .vertical
        spacing = 6
        field.attributedPlaceholder = NSAttributedString(string: placeholder, attributes: [.foregroundColor: UIColor.lightGray])
        field.textColor = .white
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.backgroundColor = UIColor.white.withAlphaComponent(0.16)
        field.layer.cornerRadius = 12
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        field.leftViewMode = .always
        field.returnKeyType = .send
        field.enablesReturnKeyAutomatically = true
        field.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        field.addAction(UIAction { [weak self] _ in self?.send() }, for: .primaryActionTriggered)
        mic = PlanCard.symbol("mic.fill", "Ask out loud") { [weak self] in self?.micTapped() }
        let row = UIStackView(arrangedSubviews: [field, mic])
        row.spacing = 6
        row.alignment = .center
        addArrangedSubview(row)
        addArrangedSubview(status)
        status.isHidden = true
        guard wide else { return }
        mic.isHidden = true
        let button = PlanCard.button("Tap to talk", "mic.fill", main: true) { [weak self] in self?.micTapped() }
        talkButton = button
        addArrangedSubview(button)
    }

    required init(coder: NSCoder) { fatalError("not used") }

    /// `busy` = still working on it, so no new question yet
    func tell(_ text: String, busy: Bool = false) {
        status.text = text
        status.isHidden = false
        field.isEnabled = !busy
        mic.isEnabled = !busy
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    func clear() { field.text = ""; status.isHidden = true }

    /// You can keep talking meanwhile: "stop" never waits for an AI
    func think(_ text: String) { tell(text) }

    func stop() {
        isClosed = true
        listener.cancel()
        field.resignFirstResponder()
    }

    private func send() {
        let question = (field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        field.resignFirstResponder()
        ask(question)
    }

    private func micTapped() {
        if isListening { listener.finish(); return }
        field.resignFirstResponder()
        mic.isEnabled = false
        Task { @MainActor [weak self] in
            let allowed = await VoiceListener.isAllowed()
            guard let self, !self.isClosed else { return }
            self.mic.isEnabled = true
            guard allowed else { self.tell(VoiceListener.Problem.notAllowed.localizedDescription); return }
            guard !self.isListening else { return }
            self.field.text = ""
            self.tell("Listening…")
            self.isListening = true
            guard let before = self.beforeListening else { self.listen(); return }
            before { [weak self] in if let self, !self.isClosed, self.isListening { self.listen() } }
        }
    }

    private func listen() {
        listener.start(names: names(), heard: { [weak self] in self?.field.text = $0 }) { [weak self] result in
            guard let self else { return }
            self.isListening = false
            self.afterListening?()
            switch result {
            case .success: self.wasTalked = true; self.send(); self.wasTalked = false
            case .failure(let problem): self.tell(problem.localizedDescription)
            }
        }
    }

    private func showMic() {
        mic.configuration?.image = UIImage(systemName: isListening ? "stop.circle.fill" : "mic.fill")
        mic.configuration?.baseForegroundColor = isListening ? .systemRed : .white
        talkButton?.configuration?.title = isListening ? "Listening… tap to send" : "Tap to talk"
        talkButton?.configuration?.baseBackgroundColor = isListening ? .systemRed : RouteLayer.routeColor
        mic.accessibilityLabel = isListening ? "Stop listening" : "Ask out loud"
    }
}
