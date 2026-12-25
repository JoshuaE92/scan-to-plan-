// Mac dev tool: draws the picture the app shows for a room. Run: tools/scan/run_room_picture.sh <scan folder> <out.png>
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 3 else { print("usage: run_room_picture.sh <scan folder> <out.png>"); exit(2) }
let began = Date()
guard let image = RoomPicture.draw(folder: URL(fileURLWithPath: args[1]), size: CGSize(width: 480, height: 360)),
      let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL, UTType.png.identifier as CFString, 1, nil) else { print("FAIL no picture"); exit(1) }
CGImageDestinationAddImage(out, image, nil)
print(CGImageDestinationFinalize(out) ? "PASS" : "FAIL", "\(image.width) x \(image.height), \(String(format: "%.2f", Date().timeIntervalSince(began))) s")
