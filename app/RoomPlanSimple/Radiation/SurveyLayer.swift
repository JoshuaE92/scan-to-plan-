/*
Scan-to-Plan addition (not part of the original sample).

Simulated radiation, step 2 in AR: make (or load) the survey readings for a scan and draw them as
colored dots on the model. The dots are children of the room's content entity, so they sit in the
same coordinate frame as the walls by construction. ALWAYS shown with a SIMULATED label.

Files (in the scan's folder, same formats as docs/ARCHITECTURE.md):
  readings.csv  "timestamp","x","y","z","counts"      <- what the app reads (like a real survey log)
  detector.json                                         <- how counts map to dose
  sources.json                                          <- the hidden answer key (written, never drawn)
*/

import RealityKit
import RoomPlan
import UIKit
import simd

struct SurveyData {
    let readings: [Reading]
    let detector: DetectorModel
}

enum SurveyLayer {

    static let seed: UInt64 = 7
    static let simulationVersion = "2-wall-shielding"     // bump when the physics changes so old saved readings are redone
    static let defaultActivityCi = 0.005       // a modest Cs-137 source: ~14 uSv/h at 1 m

    // MARK: - Load or simulate

    /// Uses readings.csv if the scan already has one. Otherwise simulates a survey along scan_path.csv
    /// with one hidden source and saves the files. Returns nil if the scan has no scan_path.csv.
    /// A finished plan keeps the readings it was agreed with, whatever version of the physics made them.
    static func loadOrCreate(scan: ScanFolder, room: CapturedRoom) -> SurveyData? {
        let readingsURL = scan.url.appendingPathComponent("readings.csv")
        let detectorURL = scan.url.appendingPathComponent("detector.json")

        // Readings we simulated earlier without wall shielding are stale: make them again.
        // (Real survey logs have no sources.json, so those are never touched.)
        let versionURL = scan.url.appendingPathComponent("survey_version.txt")
        let isOurs = FileManager.default.fileExists(atPath: scan.url.appendingPathComponent("sources.json").path)
        let upToDate = (try? String(contentsOf: versionURL, encoding: .utf8)) == simulationVersion
        if let readings = try? SurveyFiles.loadReadings(from: readingsURL), upToDate || !isOurs || scan.isClosed {
            let detector = (try? SurveyFiles.readJSON(DetectorModel.self, from: detectorURL)) ?? DetectorModel()
            return SurveyData(readings: readings, detector: detector)
        }

        guard !scan.isClosed, let path = try? SurveyFiles.loadPath(from: scan.url.appendingPathComponent("scan_path.csv")),
              let source = defaultSource(for: room) ?? floorSource(for: room, path: path) else { return nil }

        let detector = DetectorModel()
        // Walls shield the source (assumed concrete; labeled in the Key). No room.json = open air.
        let geometry = try? RoomLayout.load(from: scan.url.appendingPathComponent("room.json"))
        let readings = SurveySimulator.simulate(path: path, sources: [source], detector: detector, seed: seed,
                                                transmission: { geometry?.transmission(from: $0, to: $1) ?? 1 })
        do {
            try SurveyFiles.writeReadings(readings, to: readingsURL)
            try SurveyFiles.writeJSON(detector, to: detectorURL)
            try SurveyFiles.writeJSON([source], to: scan.url.appendingPathComponent("sources.json"))
            try simulationVersion.write(to: versionURL, atomically: true, encoding: .utf8)
        } catch {
            print("⚠️ Could not save the survey files: \(error)")
        }
        return SurveyData(readings: readings, detector: detector)
    }

    /// Hidden source on the object the scan is most sure about (storage boxes first, like a drum would be)
    static func defaultSource(for room: CapturedRoom) -> RadiationSource? {
        func rank(_ o: CapturedRoom.Object) -> Int {
            let confidence: Int
            switch o.confidence {
            case .high: confidence = 0
            case .medium: confidence = 1
            default: confidence = 2
            }
            return confidence * 2 + (o.category == .storage ? 0 : 1)
        }
        guard let object = room.objects.min(by: { rank($0) < rank($1) }) else { return nil }
        let t = object.transform.columns.3
        return RadiationSource(id: "s1", isotope: .cs137, activityCi: defaultActivityCi, position: SIMD3(t.x, t.y, t.z))
    }

    /// An empty room still gets a made-up source: on the floor, away from the walls, as far as possible from where the scan started
    static func floorSource(for room: CapturedRoom, path: [PathPoint]) -> RadiationSource? {
        guard let start = path.first?.position else { return nil }
        let floors = room.floors.map { HeatMapBuilder.footprint(corners: $0.polygonCorners, transform: $0.transform, size: $0.dimensions) }
        guard let p = HeatMapBuilder.farSpot(in: floors, from: SIMD2(start.x, start.z)) else { return nil }
        return RadiationSource(id: "s1", isotope: .cs137, activityCi: defaultActivityCi, position: SIMD3(p.x, RoomModelBuilder.floorY(of: room) + 0.3, p.y))
    }

    // MARK: - Dots

    /// Banded colors (clear steps, not a rainbow): green is the lowest band, red is the hottest the survey saw.
    /// The bands are RELATIVE to this survey's peak reading, not absolute safety levels (the legend says so).
    static let bandColors = RadiationBands.rgb.map { UIColor(red: $0.x, green: $0.y, blue: $0.z, alpha: 1) }
    static let bandEdges = RadiationBands.edges                  // fractions of the survey's peak dose

    static func band(forFractionOfPeak f: Double) -> Int {
        RadiationBands.band(forFractionOfPeak: f)
    }

    // MARK: - Legend (what the colors mean)

    struct Legend {
        let peakDoseRate: Double                       // uSv/h, estimated from the hottest reading
        let rows: [(color: UIColor, text: String)]     // hottest band first
    }

    static func peakDoseRate(_ data: SurveyData) -> Double {
        max(data.readings.map { data.detector.doseRateEstimate(counts: $0.counts) }.max() ?? 0, 1e-9)
    }

    static func legend(for data: SurveyData) -> Legend {
        let peak = peakDoseRate(data)
        let format = peak >= 10 ? "%.0f" : (peak >= 1 ? "%.1f" : "%.2f")
        func n(_ fraction: Double) -> String { String(format: format, fraction * peak) }

        var texts = ["< \(n(bandEdges[0]))"]
        for i in 1..<bandEdges.count { texts.append("\(n(bandEdges[i - 1])) to \(n(bandEdges[i]))") }
        texts.append("> \(n(bandEdges[bandEdges.count - 1]))")

        let rows = zip(bandColors, texts).map { (color: $0, text: "\($1)\u{00A0}µSv/h") }
        return Legend(peakDoseRate: peak, rows: rows.reversed())
    }

    // MARK: - Walk trail

    static let trailColor = UIColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1)    // cyan
    static let startColor = UIColor.white
    static let endColor = UIColor(red: 0.85, green: 0.2, blue: 0.85, alpha: 1)     // magenta

    /// A thin tube through the reading positions (one mesh, so it costs one draw instead of hundreds),
    /// plus a white sphere at the start and a magenta sphere at the end so the direction is clear.
    static func makeTrail(_ readings: [Reading]) -> Entity? {
        guard readings.count >= 2 else { return nil }
        let radius: Float = 0.025
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []

        for i in 0..<(readings.count - 1) {
            let a = readings[i].position, b = readings[i + 1].position
            let d = b - a
            let length = simd_length(d)
            if length < 1e-4 { continue }
            let dir = d / length
            let helper: SIMD3<Float> = abs(dir.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)
            let u = simd_normalize(simd_cross(dir, helper))
            let v = simd_cross(dir, u)
            let corners = [u + v, -u + v, -u - v, u - v]          // a square tube around the segment

            let base = UInt32(positions.count)
            for c in corners { positions.append(a + c * radius); normals.append(simd_normalize(c)) }
            for c in corners { positions.append(b + c * radius); normals.append(simd_normalize(c)) }
            for k in 0..<4 {
                let k2 = (k + 1) % 4
                let (a0, a1, b0, b1) = (base + UInt32(k), base + UInt32(k2), base + 4 + UInt32(k), base + 4 + UInt32(k2))
                indices += [a0, a1, b1, a0, b1, b0, a0, b1, a1, a0, b0, b1]
            }
        }
        guard !indices.isEmpty else { return nil }

        var descriptor = MeshDescriptor(name: "SurveyTrail")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.primitives = .triangles(indices)
        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return nil }

        var material = UnlitMaterial(color: trailColor)
        if #available(iOS 18.0, *) { material.faceCulling = .none }       // visible from every side (iOS 17: both windings below)

        let group = Entity()
        group.name = "SurveyTrail"
        group.addChild(ModelEntity(mesh: mesh, materials: [material]))

        for (reading, color) in [(readings.first!, startColor), (readings.last!, endColor)] {
            let marker = ModelEntity(mesh: .generateSphere(radius: 0.12), materials: [UnlitMaterial(color: color)])
            marker.position = reading.position
            group.addChild(marker)
        }
        return group
    }

    // MARK: - Dots

    static func makeDots(_ data: SurveyData) -> Entity {
        let layer = Entity()
        layer.name = "ReadingsLayer"

        let doses = data.readings.map { data.detector.doseRateEstimate(counts: $0.counts) }
        let peak = max(doses.max() ?? 0, 1e-9)
        let mesh = MeshResource.generateSphere(radius: 0.07)
        let materials = bandColors.map { UnlitMaterial(color: $0) }

        for (reading, dose) in zip(data.readings, doses) {
            let dot = ModelEntity(mesh: mesh, materials: [materials[band(forFractionOfPeak: max(dose, 0) / peak)]])
            dot.position = reading.position
            layer.addChild(dot)
        }
        return layer
    }
}
