/*
Scan-to-Plan addition (not part of the original sample).

Records, while a RoomPlan scan is running:
  - keyframes: a clean camera photo about every 1 s, with the camera pose and lens intrinsics
  - scan path: the camera position about 4 times a second (the "drone path" for the simulation)

Why: RoomPlan only gives boxes. To tell WHAT an object is, an image AI needs a photo, and to know
which photo shows which box we need to know where the camera was. The path drives the simulated
radiation readings.
*/

import ARKit
import CoreImage
import UIKit

@MainActor
final class KeyframeRecorder {

    // MARK: - File formats (see docs/ARCHITECTURE.md)

    struct Keyframe: Codable {
        let index: Int
        let t: Double              // seconds since the scan started
        let file: String           // e.g. "keyframes/000.jpg"
        let transform: [Float]     // 4x4 camera-to-world matrix, column-major (16 numbers), meters
        let fx: Float              // lens intrinsics in pixels of the saved image
        let fy: Float
        let cx: Float
        let cy: Float
    }

    struct KeyframeFile: Codable {
        let note: String
        let imageWidth: Int
        let imageHeight: Int
        let frames: [Keyframe]
    }

    private struct PathPoint {
        let t: Double
        let x: Float
        let y: Float
        let z: Float
    }

    // MARK: - Settings

    private let tickInterval: TimeInterval = 0.25   // path sample rate: 4 per second
    private let ticksPerKeyframe = 4                // so one keyframe per second

    // MARK: - State

    private var timer: Timer?
    private weak var arSession: ARSession?
    private var startDate = Date()
    private var tick = 0
    private var frames: [Keyframe] = []
    private var path: [PathPoint] = []
    private var imageWidth = 0
    private var imageHeight = 0

    private let stagingDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("keyframes_staging", isDirectory: true)
    private let writeQueue = DispatchQueue(label: "scan-to-plan.keyframe-writer", qos: .utility)
    private let ciContext = CIContext()

    var keyframeCount: Int { frames.count }
    var pathCount: Int { path.count }

    // MARK: - Start / stop

    /// Call when a scan starts. Clears anything left from the previous scan.
    func start(arSession: ARSession) {
        stop()
        reset()
        self.arSession = arSession
        startDate = Date()
        timer = Timer.scheduledTimer(withTimeInterval: tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.onTick() }
        }
    }

    /// Call when a scan ends. Data is kept until the next start() so it can still be exported.
    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func reset() {
        frames.removeAll()
        path.removeAll()
        tick = 0
        imageWidth = 0
        imageHeight = 0
        try? FileManager.default.removeItem(at: stagingDir)
        try? FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
    }

    // MARK: - Sampling

    private func onTick() {
        defer { tick += 1 }
        guard let frame = arSession?.currentFrame else { return }
        // Only record while tracking is good, so poses can be trusted
        guard case .normal = frame.camera.trackingState else { return }

        let t = Date().timeIntervalSince(startDate)
        let m = frame.camera.transform
        path.append(PathPoint(t: t, x: m.columns.3.x, y: m.columns.3.y, z: m.columns.3.z))

        if tick % ticksPerKeyframe == 0 {
            saveKeyframe(frame, t: t)
        }
    }

    private func saveKeyframe(_ frame: ARFrame, t: Double) {
        let index = frames.count
        let name = String(format: "%03d.jpg", index)
        let url = stagingDir.appendingPathComponent(name)

        let buffer = frame.capturedImage
        imageWidth = CVPixelBufferGetWidth(buffer)
        imageHeight = CVPixelBufferGetHeight(buffer)

        let m = frame.camera.transform
        let k = frame.camera.intrinsics
        let flat: [Float] = [
            m.columns.0.x, m.columns.0.y, m.columns.0.z, m.columns.0.w,
            m.columns.1.x, m.columns.1.y, m.columns.1.z, m.columns.1.w,
            m.columns.2.x, m.columns.2.y, m.columns.2.z, m.columns.2.w,
            m.columns.3.x, m.columns.3.y, m.columns.3.z, m.columns.3.w,
        ]
        frames.append(Keyframe(index: index, t: t, file: "keyframes/\(name)", transform: flat,
                               fx: k[0][0], fy: k[1][1], cx: k[2][0], cy: k[2][1]))

        // JPEG encoding off the main thread so scanning stays smooth
        let context = ciContext
        writeQueue.async {
            let image = CIImage(cvPixelBuffer: buffer)
            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let data = context.jpegRepresentation(of: image, colorSpace: colorSpace, options: [:]) else { return }
            try? data.write(to: url)
        }
    }

    // MARK: - Export

    /// Writes keyframes/NNN.jpg, keyframes.json and scan_path.csv into `folder`.
    func write(to folder: URL) throws {
        writeQueue.sync { }   // wait until every pending JPEG has been written

        let fm = FileManager.default
        let photosDir = folder.appendingPathComponent("keyframes", isDirectory: true)
        try fm.createDirectory(at: photosDir, withIntermediateDirectories: true)
        for frame in frames {
            let name = URL(fileURLWithPath: frame.file).lastPathComponent
            let source = stagingDir.appendingPathComponent(name)
            let destination = photosDir.appendingPathComponent(name)
            try? fm.removeItem(at: destination)
            try? fm.copyItem(at: source, to: destination)
        }

        let note = "Images are the raw camera sensor orientation (landscape): rotate 90 degrees clockwise for portrait. "
            + "transform = camera-to-world, column-major, meters, ARKit axes (camera looks down -z, y up). "
            + "fx, fy, cx, cy are in pixels of the saved image."
        let file = KeyframeFile(note: note, imageWidth: imageWidth, imageHeight: imageHeight, frames: frames)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(file).write(to: folder.appendingPathComponent("keyframes.json"))

        var csv = "t,x,y,z\n"
        for p in path {
            csv += String(format: "%.2f,%.4f,%.4f,%.4f\n", p.t, p.x, p.y, p.z)
        }
        try csv.write(to: folder.appendingPathComponent("scan_path.csv"), atomically: true, encoding: .utf8)
    }
}
