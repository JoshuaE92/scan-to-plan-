/*
Scan-to-Plan addition: what a trainer sets up for "Lead the team", and the made-up radiation in it.

Mission      = the objective, which object the source is hidden in, and each person's dose limit
HiddenSource = the rate at any spot: a quarter for every doubling of the distance, and each wall stops most of what's left.
               The same physics as the rest of the app (RadiationModel.swift, RoomLayout.swift). SIMULATED

Pure Foundation + simd, so the Mac can check it.
*/

import Foundation
import simd

struct Mission {
    enum Goal: String, Codable, CaseIterable {
        case bringOut, find, practice
        var title: String { self == .find ? "Find the source" : self == .bringOut ? "Find the source and get it out" : "Just lead the team, no goal" }
    }
    var goal = Goal.bringOut
    var hiding: String?                     // the object's name. nil = surprise me
    var limit = 50.0                        // µSv for each person
}

struct HiddenSource {
    static let rateAt1m = 1000.0            // µSv/h, made up: strong enough that staying close matters
    static let chest: Float = 1.0           // the height of the meter, m
    var at: SIMD3<Float>                    // y = above the floor
    let room: RoomLayout
    var isShut = false                      // in the lead container, with the lid on

    func rate(at p: SIMD2<Float>) -> Double {
        if isShut { return 0 }
        let meter = SIMD3(p.x, Self.chest, p.y), d = max(Double(simd_distance(meter, at)), RadiationPhysics.minDistance)
        return Self.rateAt1m * room.transmission(from: at, to: meter) / (d * d)
    }
}
