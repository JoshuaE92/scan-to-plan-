/*
Scan-to-Plan addition: a plain text diary of a training round, so we can see afterwards what you said and what came of it.

    0:12  YOU SAID     (talked) Enrico go to cabinet 7
    0:12  UNDERSTOOD   Enrico: go("Cabinet 7")
    0:12  ROUTE        Enrico to Cabinet 7: walks 9.4 m, straight line 2.1 m, in the way: sofa
    0:13  Enrico       Going to cabinet 7. The sofa is in the way, so I'm going around.

Every line is written right away, so it's there even if you close the app halfway. It stays on the iPhone until we copy it over a
cable or Wi-Fi with Xcode's tools. Nothing is uploaded. No photos and no sound, only text. The newest 30 are kept.
*/

import Foundation

final class PlayLog {
    let file: URL
    private let handle: FileHandle?
    private static let kept = 30

    static var folder: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PlayLogs") }

    init(in folder: URL = PlayLog.folder, at date: Date = Date()) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        file = folder.appendingPathComponent(f.string(from: date) + ".txt")
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = ((try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "txt" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        for url in old.dropFirst(Self.kept - 1) { try? files.removeItem(at: url) }
        if !files.fileExists(atPath: file.path) { files.createFile(atPath: file.path, contents: nil) }
        handle = try? FileHandle(forWritingTo: file)
        _ = try? handle?.seekToEnd()
        if handle == nil { print("⚠️ No diary for this round") }
    }

    deinit { try? handle?.close() }

    func add(_ t: Double, _ what: String, _ text: String) {
        let clock = String(format: "%d:%02d", Int(t) / 60, Int(t) % 60)
        let line = clock.padding(toLength: max(6, clock.count + 1), withPad: " ", startingAt: 0) + what.padding(toLength: max(13, what.count + 1), withPad: " ", startingAt: 0)
            + text.replacingOccurrences(of: "\n", with: " ") + "\n"
        try? handle?.write(contentsOf: Data(line.utf8))
    }
}
