/*
SurfaceHint.swift
What to tell someone who is looking for a place to put the model. Only plain logic, so it's tested on the Mac.
The drawing (grid, ring) is in SurfaceFinder.swift.
*/
import Foundation

enum SurfaceState: Equatable {
    case nothing        // the phone sees no surface where you aim
    case almost         // it has an idea of one, but isn't sure of the height yet
    case ready          // a tap puts the model there right away
}

struct SurfaceHint {
    var state = SurfaceState.nothing
    var pointsNear = 0                  // how many spots the phone is tracking around where you aim
    var searching = 0.0                 // seconds since the aim was last on a surface
    var foundElsewhere = false          // a confirmed surface is there, but you aim next to it
    var tapped = false                  // someone already tapped, and is waiting

    static let few = 8                  // fewer points than this: too plain, shiny or dark to read

    var text: String {
        if state == .ready { return "Surface found. Tap inside the ring to put the model there." }
        if foundElsewhere { return "Aim at the blue grid. That surface is ready." }
        if state == .almost { return "Almost. Keep moving the phone slowly from side to side." }
        if searching > 3, pointsNear < Self.few { return "This spot is hard to read. Aim at something with a pattern, like a rug, wood or paper." }
        if searching > 10 { return "Still nothing here. Try another spot, or stand a little closer." }
        if tapped { return "Reading that spot. Move the phone slowly from side to side." }
        return "Point at the floor or a table. Move the phone slowly from side to side."
    }
}
