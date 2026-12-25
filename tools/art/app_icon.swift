// Draws the app icon (the room with three robots around it). Run: swiftc -O tools/art/app_icon.swift -o /tmp/app_icon && /tmp/app_icon icon.png

import SceneKit
import AppKit
typealias V = SIMD3<Float>
func col(_ r: Double,_ g: Double,_ b: Double,_ a: Double = 1) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
func mat(_ c: NSColor, rough: Double = 0.55, glow: NSColor? = nil) -> SCNMaterial {
    let m = SCNMaterial(); m.lightingModel = .physicallyBased; m.diffuse.contents = c; m.roughness.contents = rough; m.metalness.contents = 0.0
    if let glow { m.emission.contents = glow }; m.isDoubleSided = true; m.clearCoat.contents = rough < 0.3 ? 1.0 : 0.0; m.clearCoatRoughness.contents = 0.05; return m
}
let scene = SCNScene()
func add(_ g: SCNGeometry, _ m: SCNMaterial, _ p: V, to n: SCNNode? = nil) -> SCNNode { g.materials = [m]; let k = SCNNode(geometry: g); k.simdPosition = p; (n ?? scene.rootNode).addChildNode(k); return k }
func box(_ s: V, _ p: V, _ m: SCNMaterial, r: CGFloat = 0.05) { _ = add(SCNBox(width: CGFloat(s.x), height: CGFloat(s.y), length: CGFloat(s.z), chamferRadius: r), m, p) }

// Surface from a grid of points, smooth normals
func grid(_ nu: Int, _ nv: Int, _ f: (Float, Float) -> V) -> SCNGeometry {
    var p: [V] = [], idx: [Int32] = []
    for i in 0...nu { for j in 0...nv { p.append(f(Float(i)/Float(nu), Float(j)/Float(nv))) } }
    for i in 0..<nu { for j in 0..<nv { let a = Int32(i*(nv+1)+j), b = a+Int32(nv+1); idx += [a,b,a+1, a+1,b,b+1] } }
    var n = [V](repeating: .zero, count: p.count)
    for t in stride(from: 0, to: idx.count, by: 3) { let a = Int(idx[t]), b = Int(idx[t+1]), c = Int(idx[t+2]); let k = simd_cross(p[b]-p[a], p[c]-p[a]); n[a]+=k; n[b]+=k; n[c]+=k }
    for i in 0...nu { let a = i*(nv+1); _ = a }
    for j in 0...nv { let a = j, b = nu*(nv+1)+j; if simd_length(p[a]-p[b]) < 1e-4 { let s = n[a]+n[b]; n[a]=s; n[b]=s } }
    n = n.map { simd_length($0) > 1e-9 ? simd_normalize($0) : V(0,1,0) }
    return SCNGeometry(sources: [SCNGeometrySource(vertices: p.map { SCNVector3($0) }), SCNGeometrySource(normals: n.map { SCNVector3($0) })], elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
}
func robot(at p: V, look: V, color: NSColor, glow: NSColor, size: Float, beamTo: V) {
    let r = SCNNode(); r.simdPosition = p; r.simdScale = V(repeating: size); scene.rootNode.addChildNode(r)
    let flat = simd_normalize(V(look.x, 0, look.z)); let yaw = atan2(flat.x, flat.z)
    let head = SCNNode(); head.simdOrientation = simd_quatf(angle: yaw, axis: V(0,1,0)) * simd_quatf(angle: 0.30, axis: V(1,0,0)); r.addChildNode(head)
    let R = V(0.2, 0.165, 0.19)
    _ = add(grid(64, 32) { u, v in let a = u*2 * .pi, b = v * .pi; return V(sin(b)*sin(a), cos(b), sin(b)*cos(a)) * R }, mat(col(0.97,0.98,1), rough: 0.14), .zero, to: head)
    func visor(_ w: Float, _ h: Float, _ lift: Float) -> SCNGeometry { grid(48, 12) { u, v in let a = u*2 * .pi
        let c = cos(a), s = sin(a), q: Float = 0.55; let x = w*v*copysign(pow(abs(c), q), c), y = h*v*copysign(pow(abs(s), q), s)
        return V(sin(x)*cos(y), sin(y), cos(x)*cos(y)) * R * lift } }
    _ = add(visor(0.88, 0.50, 1.03), mat(col(0.05,0.06,0.10), rough: 0.12), .zero, to: head)
    for s in [Float(-1), 1] { let e = add(SCNSphere(radius: 0.038), mat(.black, glow: glow), V(s*0.068, 0.0, 0.180), to: head); e.simdScale = V(0.85, 1.35, 0.55) }
    let prof: [(Float, Float)] = [(0,-0.20),(0.10,-0.205),(0.155,-0.24),(0.155,-0.30),(0.115,-0.38),(0.055,-0.45),(0,-0.48)]
    _ = add(grid(48, 64) { u, v in let t = v*Float(prof.count-1), i = min(Int(t), prof.count-2), f = t-Float(i)
        let g = { (k: Int) in prof[max(0,min(prof.count-1,k))] }; let a=g(i-1),b=g(i),c=g(i+1),d=g(i+2)
        func cr(_ a: Float,_ b: Float,_ c: Float,_ d: Float) -> Float { 0.5*(2*b+(c-a)*f+(2*a-5*b+4*c-d)*f*f+(3*b-a-3*c+d)*f*f*f) }
        let rad = max(0, cr(a.0,b.0,c.0,d.0)); return V(rad*sin(u*2 * .pi), cr(a.1,b.1,c.1,d.1), rad*cos(u*2 * .pi)) }, mat(color, rough: 0.75), .zero, to: r)
    r.enumerateChildNodes { n, _ in n.castsShadow = false }        // no stray shadows on the walls
    // beam
    let from = p + (head.simdOrientation.act(V(0,-0.02,0.2)))*size, d = beamTo - from, L = simd_length(d)
    let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = glow; m.transparency = 0.13; m.blendMode = .alpha; m.writesToDepthBuffer = false; m.isDoubleSided = false
    let cone = add(SCNCone(topRadius: 0.05*CGFloat(size), bottomRadius: 0.30, height: CGFloat(L)), m, from + d/2); cone.castsShadow = false
    cone.simdOrientation = simd_quatf(from: V(0,-1,0), to: simd_normalize(d)); cone.renderingOrder = 10
}

let wall = mat(col(0.90,0.93,0.98)), floorM = mat(col(0.80,0.85,0.92)), thing = mat(col(0.45,0.54,0.70)), door = mat(col(0.20,0.27,0.42))
let W: Float = 3.2, H: Float = 1.35, T: Float = 0.16
box(V(W+T,0.22,W+T), V(-T/2,-0.11,-T/2), floorM, r: 0.06)
box(V(W+T,H,T), V(-T/2,H/2,-W/2-T/2), wall, r: 0.04)
box(V(T,H,W+T), V(-W/2-T/2,H/2,-T/2), wall, r: 0.04)
// a door in the right wall, a window in the left one
box(V(0.62,1.0,0.05), V(1.12,0.5,-W/2+0.01), door, r: 0.02)
// heat map
let hot = V(-0.05,0,0.12)
for (i,(r,c)) in [(1.28,col(0.55,0.80,0.25)),(0.98,col(1.0,0.82,0.12)),(0.68,col(1.0,0.52,0.10)),(0.36,col(0.92,0.16,0.14))].enumerated() {
    let k = add(SCNCylinder(radius: CGFloat(r), height: 0.012), mat(c, rough: 0.7, glow: c.blended(withFraction: 0.72, of: .black)), hot + V(0, 0.008+Float(i)*0.010, 0)); (k.geometry as! SCNCylinder).radialSegmentCount = 96
}
// furniture: a cabinet and a low bench
box(V(0.55,0.85,0.6), V(-1.25,0.425,-1.22), thing, r: 0.05)
box(V(1.0,0.42,0.5), V(-0.95,0.21,1.27), thing, r: 0.06)

// Around the room in a circle  at different heights. Angle 0 = right side of the picture, 90 = far side
let ringR: Float = 2.62, ringY: Float = 0
func ring(_ deg: Float) -> V { let t = deg * .pi/180, k: Float = 0.70711; return V(k*(cos(t)-sin(t)), 0, k*(-cos(t)-sin(t))) * ringR + V(0, ringY, 0) }
for (deg, high, c, g) in [(Float(112), Float(2.75), col(0.46,0.27,0.92), col(0.80,0.70,1)), (14, 2.0, col(0.05,0.66,0.72), col(0.50,0.95,1)), (200, 1.30, col(0.22,0.45,0.98), col(0.62,0.82,1))] {
    let p = ring(deg) + V(0, high, 0); var toward = simd_normalize(V(hot.x-p.x, 0, hot.z-p.z)) * 0.32; toward.y = 0.05
    robot(at: p, look: simd_normalize(V(hot.x-p.x, 0, hot.z-p.z)) + V(0.5,0,0.5), color: c, glow: g, size: 2.3, beamTo: hot - toward)
}

let key = SCNLight(); key.type = .directional; key.intensity = 1150; key.color = col(1,0.97,0.92); key.castsShadow = true; key.shadowMapSize = CGSize(width: 4096, height: 4096); key.shadowRadius = 14; key.shadowSampleCount = 48; key.shadowColor = NSColor(white: 0, alpha: 0.5); key.orthographicScale = 5; key.shadowMode = .forward
let kn = SCNNode(); kn.light = key; kn.simdPosition = V(3,7,5); kn.simdLook(at: .zero); scene.rootNode.addChildNode(kn)
let fill = SCNLight(); fill.type = .directional; fill.intensity = 330; fill.color = col(0.75,0.83,1); let fn = SCNNode(); fn.light = fill; fn.simdPosition = V(-1,3,7); fn.simdLook(at: .zero); scene.rootNode.addChildNode(fn)
let amb = SCNLight(); amb.type = .ambient; amb.intensity = 420; amb.color = col(0.80,0.87,1); let an = SCNNode(); an.light = amb; scene.rootNode.addChildNode(an)

let cam = SCNCamera(); cam.fieldOfView = 24; cam.zNear = 1; cam.zFar = 60; cam.screenSpaceAmbientOcclusionIntensity = 1.1; cam.screenSpaceAmbientOcclusionRadius = 0.35
let cn = SCNNode(); cn.camera = cam; let aim = V(0,1.12,0); cn.simdPosition = aim + simd_normalize(V(1,0.88,1))*15.9; cn.simdLook(at: aim); scene.rootNode.addChildNode(cn)

let N = 1024
let bg = NSImage(size: NSSize(width: N, height: N), flipped: false) { r in NSGradient(colors: [col(0.17,0.16,0.42), col(0.05,0.06,0.16)])!.draw(in: r, angle: -90); return true }
scene.background.contents = bg
let R = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil); R.scene = scene; R.pointOfView = cn
let img = R.snapshot(atTime: 0, with: CGSize(width: N*2, height: N*2), antialiasingMode: .multisampling4X)
try! NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
