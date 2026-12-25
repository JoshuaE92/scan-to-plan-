// Makes the deliberately bad test photos (dark, blurred, mostly blocked) from clear ones.
// Run from the project folder: swift tools/identify/make_unclear_photos.swift
import CoreImage
import Foundation
struct Photo: Decodable { let id: String; let file: String; let unclear: String? }
let folder = URL(fileURLWithPath: "data/identify_test")
let photos = try JSONDecoder().decode([Photo].self, from: Data(contentsOf: folder.appendingPathComponent("photos_new.json")))
let context = CIContext()
for p in photos where p.file != p.id + ".jpg" {
    let image = CIImage(contentsOf: folder.appendingPathComponent("photos/\(p.id).jpg"))!
    let e = image.extent
    var out = image
    switch p.unclear {
    case "dark":
        out = image.applyingFilter("CIExposureAdjust", parameters: ["inputEV": -8.0])
    case "blur":
        out = image.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: ["inputRadius": e.width * 0.035]).cropped(to: e)
    default: // a plain brown panel in front, leaving a strip on the right
        let panel = CIImage(color: CIColor(red: 0.45, green: 0.35, blue: 0.25)).cropped(to: CGRect(x: e.minX, y: e.minY, width: e.width * 0.92, height: e.height))
        out = panel.composited(over: image)
    }
    try context.writeJPEGRepresentation(of: out, to: folder.appendingPathComponent("photos/\(p.file)"), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
}
