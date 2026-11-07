import Foundation
import RealityKit
import UIKit

/// 魔法のじゅうたん. 前から後ろへ 10 枚の帯をつないだもので, 帯を少しずつ傾けて
/// 布が波打つように見せる(`Tools/blender/build_carpet.py` の `wave_angles` と同じ式).
///
/// 1 枚の板を毎コマ作り直すより軽い(帯の向きを変えるだけ).
@MainActor
final class CarpetRig {
    let root = Entity()
    private var strips: [ModelEntity] = []
    private var phase: Float = 0
    private var amp: Float = 0.04

    static let length: Float = 1.9
    static let stripCount = 10

    init(assets: AssetLibrary, pattern: CarpetPattern) throws {
        let parts = try assets.namedMeshes("Carpet")
        // "Strip_3" → 3 の順に並べる.
        let sorted = parts.sorted { Self.number($0.0) < Self.number($1.0) }
        let texture = try assets.texture("Carpet_\(pattern.rawValue)", ext: "png")
        let material = Materials.carpet(texture)
        for (i, (_, mesh)) in sorted.enumerated() {
            let data = MeshData(positions: mesh.positions, normals: mesh.normals, uvs: mesh.uvs, indices: mesh.indices)
            let e = ModelEntity(mesh: try data.meshResource(name: "CarpetStrip_\(i)"), materials: [material])
            root.addChild(e)
            strips.append(e)
        }
        // 乗る人(石油王など): Resources/Models/Rider.usdz があれば, じゅうたんのまん中にすわらせる.
        // くわしい約束は docs/CHARACTER.md.
        if let rider = try? assets.model("Rider") {
            rider.position = SIMD3(0, 0.015, 0.12)
            root.addChild(rider)
        }
        update(dt: 0, speed01: 0.2, turbulence: 0, climb: 0)
    }

    /// 毎コマ. 速いほど・風が強いほど, 大きく速く波打つ.
    func update(dt: Float, speed01: Float, turbulence: Float, climb: Float) {
        phase += dt * (4.0 + 7.0 * speed01)
        let target: Float = 0.03 + 0.05 * speed01 + 0.04 * min(turbulence, 1)
        amp += (target - amp) * approach(2, dt)
        let n = strips.count
        guard n > 0 else { return }
        let step = Self.length / Float(n)
        var pos = SIMD3<Float>(0, 0, -Self.length / 2)
        var total: Float = 0
        // 上っているときは後ろが少し下がり, 下っているときは少し上がる(風を受ける感じ).
        let lean = clamp(climb, -0.5, 0.5) * 0.025
        for i in 0..<n {
            let k = Float(i) / Float(max(n - 1, 1))
            total += amp * sin(phase - Float(i) * 0.75) * (0.4 + 0.6 * k) + lean * k
            let rot = simd_quatf(angle: total, axis: SIMD3(1, 0, 0))
            let z0 = -Self.length / 2 + step * Float(i)
            strips[i].transform = Transform(scale: .one, rotation: rot, translation: pos - rot.act(SIMD3(0, 0, z0)))
            pos += rot.act(SIMD3(0, 0, step))
        }
    }

    private static func number(_ name: String) -> Int {
        Int(name.split(separator: "_").last.map(String.init)?.prefix { $0.isNumber } ?? "") ?? 0
    }
}
