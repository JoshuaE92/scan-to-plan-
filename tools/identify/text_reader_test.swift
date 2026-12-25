// Smart Identify step 2: how well does Apple's offline text reader find warning words on the test photos?
// Run from the project folder: swift tools/identify/text_reader_test.swift
import Foundation
import Vision

struct Photo: Decodable { let id: String; let answer: String; let english_hazard_words: [String] }
let folder = URL(fileURLWithPath: "data/identify_test")
let photos = try JSONDecoder().decode([Photo].self, from: Data(contentsOf: folder.appendingPathComponent("photos.json")))
// Specific words only. "Caution" alone is left out because wet floor signs say it too.
let hazardWords = ["radioactive", "radiation", "x-ray", "flammable", "corrosive", "explosive", "toxic", "poison", "biohazard"]

var found = 0, missed = 0, falseAlarms = 0, correctlyQuiet = 0
for p in photos {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["en-US"]
    try VNImageRequestHandler(url: folder.appendingPathComponent("photos/\(p.id).jpg")).perform([request])
    let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ").lowercased()
    let hits = hazardWords.filter { text.contains($0) }
    let expected = !p.english_hazard_words.isEmpty
    switch (expected, !hits.isEmpty) {
    case (true, true): found += 1; print("FOUND   \(p.id) \(hits)")
    case (true, false): missed += 1; print("MISSED  \(p.id) wanted \(p.english_hazard_words), read: \(text.prefix(120))")
    case (false, true): falseAlarms += 1; print("FALSE   \(p.id) (\(p.answer)) \(hits), read: \(text.prefix(120))")
    default: correctlyQuiet += 1
    }
}
print("\nPhotos with English warning words: found \(found), missed \(missed)")
print("Photos without: correctly quiet \(correctlyQuiet), false alarms \(falseAlarms)")
