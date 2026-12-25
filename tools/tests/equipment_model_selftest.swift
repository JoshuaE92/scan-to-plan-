// Mac test: every equipment model's 3D size matches its catalog configuration (no distortion). Run: tools/tests/run_equipment_model_selftest.sh
import Foundation
import RealityKit

var failed = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failed += 1 } }

@MainActor func run() {
    for spec in EquipmentCatalog.all {
        for c in spec.configurations {
            let e = EquipmentModels.make(spec, c)
            let b = e.visualBounds(relativeTo: nil)
            let len = b.max.x - b.min.x, wid = b.max.z - b.min.z, hgt = b.max.y - b.min.y
            print(String(format: "  %@ %@: model %.3f x %.3f x %.3f (L x W x H), spec %.3f x %.3f x %.3f, front %.3f rear %.3f floor %.3f",
                         spec.name, c.name, len, wid, hgt, c.length, c.width, c.height, b.max.x, b.min.x, b.min.y))
            // The model may sit INSIDE the envelope by a little (rounded parts) but never outside it
            check("\(spec.name) \(c.name): length within 3 cm of spec", abs(len - c.length) <= 0.03 && b.max.x <= c.maxX + 0.005 && b.min.x >= c.minX - 0.005)
            check("\(spec.name) \(c.name): width within 3 cm, never wider", abs(wid - c.width) <= 0.03 && wid <= c.width + 0.005)
            check("\(spec.name) \(c.name): height within 3 cm, never taller", abs(hgt - c.height) <= 0.03 && b.max.y <= c.height + 0.005)
            check("\(spec.name) \(c.name): sits on the floor", abs(b.min.y) <= 0.01)
        }
    }
}
MainActor.assumeIsolated { run() }
print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
