/*
Scan-to-Plan addition.

Goes through the suggested labels one at a time: the scan photo of the object, the suggested name, and
Keep / Change name / Reject / Skip. Skipped ones stay pending. The label logic is AutoLabel.swift.
*/

import RoomPlan
import UIKit

final class LabelReviewViewController: UIViewController {
    private let scan: ScanFolder
    private let room: CapturedRoom
    private let pending: [Tag]
    private let onAnswer: (Tag) -> Void         // called with the updated tag, once per answer
    private let keyframes: KeyframeLookup?
    private let layout: RoomLayout?
    private var index = 0

    private let counter = UILabel()
    private let photo = UIImageView()
    private let noPhoto = UILabel()
    private let name = UILabel()
    private let reason = UILabel()

    init(scan: ScanFolder, room: CapturedRoom, pending: [Tag], onAnswer: @escaping (Tag) -> Void) {
        self.scan = scan; self.room = room; self.pending = pending; self.onAnswer = onAnswer
        keyframes = KeyframeLookup.load(scanFolder: scan.url)
        layout = try? RoomLayout.load(from: scan.url.appendingPathComponent("room.json"))
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        for (label, size, weight) in [(counter, CGFloat(14), UIFont.Weight.semibold), (name, 26, .bold), (reason, 14, .regular), (noPhoto, 16, .regular)] {
            label.font = .systemFont(ofSize: size, weight: weight)
            label.textColor = .white
            label.textAlignment = .center
            label.numberOfLines = 0
            label.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        noPhoto.text = "No clear scan photo of this object."
        photo.contentMode = .scaleAspectFit
        photo.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        photo.setContentHuggingPriority(.defaultLow, for: .vertical)

        let answers = UIStackView(arrangedSubviews: [
            button("Reject", .systemRed) { [weak self] in self?.answer { AutoLabel.reject($0) } },
            button("Change name", .darkGray) { [weak self] in self?.askForName() },
            button("Keep", .systemGreen) { [weak self] in self?.answer { AutoLabel.confirm($0) } },
        ])
        answers.spacing = 8
        answers.distribution = .fillEqually
        let others = UIStackView(arrangedSubviews: [
            button("Close", .clear) { [weak self] in self?.dismiss(animated: true) },
            button("Skip for now", .clear) { [weak self] in self?.next() },
        ])
        others.distribution = .fillEqually

        let stack = UIStackView(arrangedSubviews: [counter, photo, noPhoto, name, reason, answers, others])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: safe.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -12),
            answers.heightAnchor.constraint(equalToConstant: 50),
        ])
        show()
    }

    private func button(_ title: String, _ color: UIColor, _ action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.filled()
        config.title = title
        config.baseBackgroundColor = color
        config.baseForegroundColor = .white
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4)
        return UIButton(configuration: config, primaryAction: UIAction { _ in action() })
    }

    private func show() {
        guard index < pending.count else { dismiss(animated: true); return }
        let tag = pending[index]
        counter.text = "Suggested label \(index + 1) of \(pending.count)"
        name.text = tag.label + "?"
        reason.text = tag.note
        let image = cropped(for: tag)
        photo.image = image
        photo.alpha = image == nil ? 0 : 1      // keeps its space, so the buttons don't jump around
        noPhoto.isHidden = image != nil
    }

    private func cropped(for tag: Tag) -> UIImage? {
        guard let keyframes, let object = room.objects.first(where: { $0.identifier.uuidString == tag.anchorObjectId }) else { return nil }
        return ObjectPhoto.crop(of: object, scan: scan, keyframes: keyframes, layout: layout)
    }

    private func answer(_ change: (Tag) -> Tag) {
        guard index < pending.count else { return }     // a second tap while the screen is closing
        onAnswer(change(pending[index]))
        next()
    }

    private func next() { index += 1; show() }

    private func askForName() {
        guard index < pending.count else { return }
        let alert = UIAlertController(title: "What is it?", message: nil, preferredStyle: .alert)
        alert.addTextField { [tag = pending[index]] in $0.text = tag.label; $0.autocapitalizationType = .sentences; $0.clearButtonMode = .always }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
            let typed = alert?.textFields?.first?.text.map { String($0.prefix(Tag.longestLabel)) }
            self?.answer { AutoLabel.confirm($0, newLabel: typed) }
        })
        present(alert, animated: true)
    }
}

/// The scan photo cropped to one object: shown to the person here, and handed to the labeler
enum ObjectPhoto {
    static func crop(of object: CapturedRoom.Object, scan: ScanFolder, keyframes: KeyframeLookup, layout: RoomLayout?) -> UIImage? {
        let t = object.transform.columns.3
        let corners = KeyframeLookup.boxCorners(transform: object.transform, size: object.dimensions)
        guard let match = keyframes.best(for: SIMD3(t.x, t.y, t.z), room: layout),
              let rect = keyframes.cropRect(corners: corners, in: match.frame) else { return nil }
        return ScanPhotoViewController.croppedImage(scan: scan, match: match, rect: rect)
    }

    /// Redrawn so the pixels themselves are upright (an AI may ignore the "turn me" flag), longest side at most `maxSide`
    static func jpeg(_ image: UIImage, maxSide: CGFloat = 1024) -> Data? {
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
