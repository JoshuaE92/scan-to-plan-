/*
Scan-to-Plan addition (not part of the original sample).

Simulated radiation, step 3 in AR: draw the HeatMapGrid as colored floor tiles.
Same bands and colors as the dots (SurveyLayer), so the legend covers both.
Tiles near a reading are drawn stronger; tiles far from any reading are faded (less certain).
One mesh per color and certainty level (8 to 10 entities), not one per tile.
Always shown with the SIMULATED label (WorkspaceARViewController).
*/

import RealityKit
import RoomPlan
import UIKit
import simd

enum HeatMapProvider {
    /// Builds the whole-floor estimate for this survey, saves heatmap.json next to the readings,
    /// and returns the floor layer to draw (nil if the scan has no floor outline).
    /// A finished plan shows the heat map it was agreed with.
    static func layer(scan: ScanFolder, room: CapturedRoom, survey: SurveyData) -> Entity? {
        let floorY = RoomModelBuilder.floorY(of: room), walls = try? RoomLayout.load(from: scan.url.appendingPathComponent("room.json"))
        if scan.isClosed {
            guard let saved = try? SurveyFiles.readJSON(HeatMapGrid.self, from: scan.url.appendingPathComponent("heatmap.json")) else { return nil }
            return HeatMapLayer.make(grid: saved, floorY: floorY)
        }
        let footprint = room.floors.map { HeatMapBuilder.footprint(corners: $0.polygonCorners, transform: $0.transform, size: $0.dimensions) }
        guard let grid = HeatMapBuilder.build(readings: survey.readings, detector: survey.detector, footprint: footprint, floorY: floorY,
                                              transmission: { walls?.transmission(from: $0, to: $1) ?? 1 }) else { return nil }
        do {
            try SurveyFiles.writeJSON(grid, to: scan.url.appendingPathComponent("heatmap.json"))
        } catch {
            print("⚠️ Could not save heatmap.json: \(error)")
        }
        return HeatMapLayer.make(grid: grid, floorY: floorY)
    }
}

enum HeatMapLayer {

    static let nearDistance: Float = 2.0       // m: within this of a reading = fairly reliable
    static let farDistance: Float = 4.0        // m: beyond this = not drawn at all
    static let nearOpacity: Float = 0.75
    static let farOpacity: Float = 0.28

    /// `countsPeak`: only for readings that aren't a dose. Then the colors are relative to that peak instead of fixed levels
    static func make(grid: HeatMapGrid, countsPeak: Double? = nil, floorY: Float) -> Entity {
        let layer = Entity()
        layer.name = "HeatMapLayer"

        // key = band * 2 + certainty (0 = near a reading, 1 = far)
        var positions = [Int: [SIMD3<Float>]]()
        var indices = [Int: [UInt32]]()

        let y = floorY + 0.02                  // just above the floor slab
        let r = grid.resolution
        for row in 0..<grid.height {
            for col in 0..<grid.width {
                let i = row * grid.width + col
                guard grid.inside[i] else { continue }
                let distance = grid.uncertainty[i]
                if distance > farDistance { continue }

                let band = countsPeak.map { RadiationBands.band(forFractionOfPeak: Double(grid.values[i]) / $0) } ?? DoseBands.band(Double(grid.values[i]))
                let key = band * 2 + (distance <= nearDistance ? 0 : 1)

                let x0 = grid.originX + Float(col) * r, z0 = grid.originZ + Float(row) * r
                let base = UInt32(positions[key, default: []].count)
                positions[key, default: []] += [SIMD3(x0, y, z0), SIMD3(x0 + r, y, z0), SIMD3(x0 + r, y, z0 + r), SIMD3(x0, y, z0 + r)]
                indices[key, default: []] += [base, base + 2, base + 1, base, base + 3, base + 2, base, base + 1, base + 2, base, base + 2, base + 3] // both windings: visible from either side even where faceCulling (iOS 18+) is unavailable
            }
        }

        for key in positions.keys.sorted() {
            guard let points = positions[key], let triangles = indices[key] else { continue }
            var descriptor = MeshDescriptor(name: "HeatMap\(key)")
            descriptor.positions = MeshBuffers.Positions(points)
            descriptor.normals = MeshBuffers.Normals([SIMD3<Float>](repeating: SIMD3(0, 1, 0), count: points.count))
            descriptor.primitives = .triangles(triangles)
            guard let mesh = try? MeshResource.generate(from: [descriptor]) else { continue }

            var material = UnlitMaterial(color: (countsPeak == nil ? SurveyLayer.doseColors : SurveyLayer.bandColors)[key / 2])
            material.blending = .transparent(opacity: .init(floatLiteral: key % 2 == 0 ? nearOpacity : farOpacity))
            if #available(iOS 18.0, *) { material.faceCulling = .none }

            let tiles = ModelEntity(mesh: mesh, materials: [material])
            // Same draw-order group as the walls: the floor first, then these tiles, then walls and the rest
            RoomModelBuilder.setDrawOrder(tiles, Int32(1 + key))
            layer.addChild(tiles)
        }
        return layer
    }
}
