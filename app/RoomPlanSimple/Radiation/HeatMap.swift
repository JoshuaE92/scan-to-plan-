/*
Scan-to-Plan addition (not part of the original sample).

Simulated radiation, step 3: turn the readings (a line of measurements along the walk) into an
estimate for the WHOLE floor. Pure Foundation + simd, so it is tested on the Mac.

Method (v1, docs/ARCHITECTURE.md): inverse-distance weighting on a 0.1 m grid.
Each cell = average of all readings' dose estimates, weighted by 1 / distance^2.
Cells outside the room's floor outline are masked out.
For every cell we also keep its UNCERTAINTY = distance to the nearest reading. Far from any
reading the value is a guess, and the map shows that.

Grid layout follows the ROS OccupancyGrid convention: row-major, origin = lower corner of cell (0,0),
resolution in meters. Here the two ground axes are x and z (y is up).
*/

import Foundation
import simd

/// The floor colors: fixed levels, so a color means the same in every room (decided Dec 27; before, red was only "the hottest here").
/// 50 and 1,000 µSv/h are DOE's lines (5 and 100 mrem in an hour, 10 CFR 835.2). 5 is our own, to show where it starts. Green is low, never "safe".
enum DoseBands {
    static let edges: [Double] = [5, 50, 1000]              // µSv/h
    static let rgb: [SIMD3<Double>] = [RadiationBands.rgb[0], RadiationBands.rgb[2], RadiationBands.rgb[3], RadiationBands.rgb[4]]
    static let words = ["low", "a little raised", "radiation area", "high radiation area"]
    static func band(_ rate: Double) -> Int { edges.firstIndex { rate <= $0 } ?? rgb.count - 1 }
}

/// Only for readings without a dose (the real robot survey is in counts per second): fractions of that survey's peak
enum RadiationBands {
    static let rgb: [SIMD3<Double>] = [[0.17, 0.63, 0.17], [0.62, 0.80, 0.23], [0.95, 0.84, 0.00], [0.95, 0.56, 0.17], [0.84, 0.15, 0.16]]
    static let edges: [Double] = [0.05, 0.15, 0.35, 0.65]
    static func band(forFractionOfPeak f: Double) -> Int { edges.firstIndex { f < $0 } ?? rgb.count - 1 }
}

struct HeatMapGrid: Codable {
    let originX: Float            // meters, scan frame: lower-x edge of column 0
    let originZ: Float            // meters, scan frame: lower-z edge of row 0
    let resolution: Float         // meters per cell
    let width: Int                // cells along x
    let height: Int               // cells along z
    let unit: String
    let values: [Float]           // estimated dose rate (uSv/h), index = row * width + col
    let uncertainty: [Float]      // distance (m) to the nearest reading
    let inside: [Bool]            // is the cell center inside the room?

    // Matches heatmap.json in docs/ARCHITECTURE.md: {"origin":[x0,z0],"resolution","width","height","unit","values","uncertainty"}
    enum CodingKeys: String, CodingKey {
        case origin, resolution, width, height, unit, values, uncertainty, inside
    }

    init(originX: Float, originZ: Float, resolution: Float, width: Int, height: Int,
         unit: String, values: [Float], uncertainty: [Float], inside: [Bool]) {
        self.originX = originX; self.originZ = originZ; self.resolution = resolution
        self.width = width; self.height = height; self.unit = unit
        self.values = values; self.uncertainty = uncertainty; self.inside = inside
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let origin = try c.decode([Float].self, forKey: .origin)
        func bad(_ why: String) -> DecodingError { .dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "heatmap.json: " + why)) }
        guard origin.count == 2, origin.allSatisfy(\.isFinite) else { throw bad("origin isn't two numbers") }
        originX = origin[0]; originZ = origin[1]
        resolution = try c.decode(Float.self, forKey: .resolution)
        width = try c.decode(Int.self, forKey: .width)
        height = try c.decode(Int.self, forKey: .height)
        unit = try c.decode(String.self, forKey: .unit)
        values = try c.decode([Float].self, forKey: .values)
        uncertainty = try c.decode([Float].self, forKey: .uncertainty)
        inside = try c.decode([Bool].self, forKey: .inside)
        // Everything that draws or walks this grid counts on these. A damaged file has to fail here, not later in a drawing
        guard resolution.isFinite, resolution > 0.001, (1...4000).contains(width), (1...4000).contains(height) else { throw bad("impossible size") }
        guard values.count == width * height, uncertainty.count == values.count, inside.count == values.count else { throw bad("wrong number of cells") }
        guard zip(values, inside).allSatisfy({ !$1 || $0.isFinite }) else { throw bad("a value isn't a number") }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode([originX, originZ], forKey: .origin)
        try c.encode(resolution, forKey: .resolution)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(unit, forKey: .unit)
        try c.encode(values, forKey: .values)
        try c.encode(uncertainty, forKey: .uncertainty)
        try c.encode(inside, forKey: .inside)
    }

    func cellCenter(col: Int, row: Int) -> SIMD2<Float> {
        SIMD2(originX + (Float(col) + 0.5) * resolution, originZ + (Float(row) + 0.5) * resolution)
    }
}

/// Works out where one source has to be, and how strong, from the readings alone (it never sees sources.json).
/// Tries spots all over the floor: at the right one, every reading fits "strength x what the walls let through / distance squared".
struct SourceFinder {
    let position: SIMD3<Float>
    let rateAt1m: Double                 // µSv/h
    let error: Double                    // how far off a typical reading is: 0.1 = about 10%
    private let transmission: (SIMD3<Float>, SIMD3<Float>) -> Double

    func doseRate(at p: SIMD3<Float>) -> Double { rateAt1m * Self.share(position, p, transmission) }

    private static func share(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: (SIMD3<Float>, SIMD3<Float>) -> Double) -> Double {
        let r = max(Double(simd_distance(a, b)), RadiationPhysics.minDistance)
        return t(a, b) / (r * r)
    }

    /// nil = the readings don't look like one source (too few, too flat, or several sources). Then the map is only blended
    static func find(readings: [Reading], doses: [Float], footprint: [[SIMD2<Float>]], lo: SIMD2<Float>, hi: SIMD2<Float>, floorY: Float,
                     transmission: @escaping (SIMD3<Float>, SIMD3<Float>) -> Double) -> SourceFinder? {
        let clear = readings.indices.filter { doses[$0] > 1 }, use = stride(from: 0, to: clear.count, by: max(clear.count / 80, 1)).map { clear[$0] }
        guard use.count >= 20, let most = use.map({ doses[$0] }).max(), let least = use.map({ doses[$0] }).min(), most > least * 3 else { return nil }

        func fit(_ p: SIMD3<Float>) -> SourceFinder {
            let logs = use.map { log(Double(doses[$0])) - log(max(share(p, readings[$0].position, transmission), 1e-9)) }
            let mean = logs.reduce(0, +) / Double(logs.count)
            return SourceFinder(position: p, rateAt1m: exp(mean), error: (logs.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(logs.count)).squareRoot(), transmission: transmission)
        }
        let step = max(0.3, ((hi.x - lo.x) * (hi.y - lo.y) / 1500).squareRoot())       // at most about 1,500 spots, also in a big building
        var best: SourceFinder?
        for x in stride(from: lo.x + step / 2, to: hi.x, by: step) { for z in stride(from: lo.y + step / 2, to: hi.y, by: step) {
            guard footprint.contains(where: { HeatMapBuilder.pointInPolygon([x, z], $0) }) else { continue }
            let new = fit([x, floorY + 0.5, z])
            if new.error < best?.error ?? .infinity { best = new }
        } }
        for near in [step / 2, step / 6] {                      // then closer and closer around the best one, up and down too
            guard let around = best?.position else { return nil }
            for a in -2...2 { for b in -2...2 { for h in -3...3 {
                let new = fit([around.x + Float(a) * near, max(around.y + Float(h) * near * 2, floorY), around.z + Float(b) * near])
                if new.error < best?.error ?? .infinity { best = new }
            } } }
        }
        return best.flatMap { $0.error < 0.35 ? $0 : nil }
    }
}

enum HeatMapBuilder {

    /// - footprint: the room's floor outline(s) as polygons in (x, z) meters, scan frame
    static func build(
        readings: [Reading],
        detector: DetectorModel,
        footprint: [[SIMD2<Float>]],
        resolution: Float = 0.1,
        floorY: Float = 0,
        transmission: ((SIMD3<Float>, SIMD3<Float>) -> Double)? = nil
    ) -> HeatMapGrid? {
        let corners = footprint.flatMap { $0 }
        guard !readings.isEmpty, let first = corners.first else { return nil }

        var lo = first, hi = first
        for c in corners { lo = simd_min(lo, c); hi = simd_max(hi, c) }
        let width = max(1, Int(((hi.x - lo.x) / resolution).rounded(.up)))
        let height = max(1, Int(((hi.y - lo.y) / resolution).rounded(.up)))

        let doses = readings.map { Float(max(detector.doseRateEstimate(counts: $0.counts), 0)) }   // noise can dip below 0
        let rx = readings.map { $0.position.x }
        let rz = readings.map { $0.position.z }

        // With the walls known: first find the source the readings point to, then only blend what it doesn't explain.
        // Blending alone smears it: with a 0.5 Ci source it gave 40% of a real room's floor the right color, this way 98%
        let found = transmission.flatMap { SourceFinder.find(readings: readings, doses: doses, footprint: footprint, lo: lo, hi: hi, floorY: floorY, transmission: $0) }
        let small = 0.1                                       // µSv/h, so nothing divides by 0
        let off = found.map { f in zip(readings, doses).map { Float(log((Double($1) + small) / (f.doseRate(at: $0.position) + small))) } }
        let walkY = readings.map { $0.position.y }.sorted()[readings.count / 2]        // the height it was measured at

        var values = [Float](repeating: 0, count: width * height)
        var uncertainty = [Float](repeating: 0, count: width * height)
        var inside = [Bool](repeating: false, count: width * height)

        for row in 0..<height {
            for col in 0..<width {
                let center = SIMD2(lo.x + (Float(col) + 0.5) * resolution, lo.y + (Float(row) + 0.5) * resolution)
                guard footprint.contains(where: { pointInPolygon(center, $0) }) else { continue }

                var weightSum: Float = 0, weighted: Float = 0, nearest2 = Float.greatestFiniteMagnitude
                let blend = off ?? doses
                for i in 0..<readings.count {
                    let dx = center.x - rx[i], dz = center.y - rz[i]
                    let d2 = dx * dx + dz * dz
                    nearest2 = min(nearest2, d2)
                    let w = 1 / (d2 + 0.0025)          // + (5 cm)^2 so a reading right on a cell center can't divide by zero
                    weightSum += w
                    weighted += w * blend[i]
                }
                let index = row * width + col
                let average = weighted / weightSum
                values[index] = found.map { Float(max(($0.doseRate(at: SIMD3(center.x, walkY, center.y)) + small) * exp(Double(average)) - small, 0)) } ?? average
                uncertainty[index] = nearest2.squareRoot()
                inside[index] = true
            }
        }
        return HeatMapGrid(originX: lo.x, originZ: lo.y, resolution: resolution, width: width, height: height,
                           unit: "uSv/h", values: values, uncertainty: uncertainty, inside: inside)
    }

    /// The floor spot farthest from `start` that isn't right by a wall (anywhere on the floor if it's that small)
    static func farSpot(in floors: [[SIMD2<Float>]], from start: SIMD2<Float>) -> SIMD2<Float>? {
        let all = floors.flatMap { $0 }
        guard var lo = all.first else { return nil }
        var hi = lo
        for p in all { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        for away in [Float(0.7), 0.3, 0] {
            let around: [SIMD2<Float>] = [[0, 0], [away, 0], [-away, 0], [0, away], [0, -away]]
            var best: SIMD2<Float>?
            for x in stride(from: lo.x + 0.1, to: hi.x, by: 0.2) { for z in stride(from: lo.y + 0.1, to: hi.y, by: 0.2) {
                let p = SIMD2(x, z)
                guard floors.contains(where: { f in around.allSatisfy { pointInPolygon(p + $0, f) } }) else { continue }
                if best.map({ simd_distance(p, start) > simd_distance($0, start) }) ?? true { best = p }
            } }
            if let best { return best }
        }
        return nil
    }

    /// Ray casting: is the point inside the polygon? (works for concave outlines like a house)
    static func pointInPolygon(_ p: SIMD2<Float>, _ polygon: [SIMD2<Float>]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var isInside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x {
                isInside.toggle()
            }
            j = i
        }
        return isInside
    }

    /// A RoomPlan floor gives its outline corners in the floor's own 2D frame; the transform puts them into the scan frame.
    /// Returns the outline as (x, z) points. RoomPlan leaves the corners out for a plain rectangle (seen on walls), so then `size` makes them.
    static func footprint(corners: [SIMD3<Float>], transform: simd_float4x4, size: SIMD3<Float> = .zero) -> [SIMD2<Float>] {
        let w = size.x / 2, d = size.y / 2
        return (corners.count >= 3 || w <= 0 || d <= 0 ? corners : [[-w, -d, 0], [w, -d, 0], [w, d, 0], [-w, d, 0]]).map { c in
            let world = transform * SIMD4<Float>(c.x, c.y, c.z, 1)
            return SIMD2(world.x, world.z)
        }
    }
}
