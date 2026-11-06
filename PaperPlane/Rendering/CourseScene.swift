import Foundation
import RealityKit
import UIKit

/// 1 コースぶんの景色(地形・崖・水・小物・リング・雲・上昇気流・空のドーム).
///
/// 組み立ては `build` で 1 回だけ. 毎コマの `update` では, 見える区画だけを
/// 表示し, 水を流し, 雲をカメラへ向け, リングを光らせる.
@MainActor
final class CourseScene {
    struct RingVisual {
        let entity: ModelEntity
        let data: CourseData.Ring
        var collectedAt: Float?
    }

    struct CloudVisual {
        let entity: ModelEntity
        let texture: TextureResource
        let position: Vec3
        let width: Float
        var lastOpacity: Float = -1
    }

    let root = Entity()
    let world: CourseWorld
    private(set) var rings: [RingVisual] = []
    private var finishEntity: ModelEntity?
    private var chunks: [(entity: Entity, zMax: Float, zMin: Float)] = []
    private var waterEntities: [ModelEntity] = []
    private var waterNormal: TextureResource?
    private var clouds: [CloudVisual] = []
    private var updraftEntities: [Entity] = []
    private var cloudTint: UIColor = .white
    private var skyDome: Entity?
    private var lastWaterUpdate: Float = 0
    private var lastRingGlow: Float = 0
    private var highlightedRing: Int?

    /// ねらっていないリングの光の強さ.
    static let idleGlow: Float = 0.5

    private init(world: CourseWorld) { self.world = world }

    // MARK: - 組み立て

    static func build(world: CourseWorld, assets: AssetLibrary, quality: GameSettings.Quality,
                      progress: @escaping (Double) -> Void) async throws -> CourseScene {
        let scene = CourseScene(world: world)
        let data = world.data
        let uv = assets.detectUVOrigin()
        progress(0.05)

        // 小物の形(RealityKit で読み込んだ USDZ から頂点を取り出す).
        var propMeshes: [String: [MeshData]] = [:]
        let names = Set(data.chunks.flatMap { $0.props.map(\.name) })
        for name in names {
            if let variants = try? assets.propMeshes(name) {
                propMeshes[name] = variants.map { MeshData(positions: $0.positions, normals: $0.normals, uvs: $0.uvs, indices: $0.indices) }
            }
        }
        progress(0.15)

        // メッシュの材料は重いので, 画面を止めないよう裏で作る.
        // (裏の処理には, 書き換えられない let の値だけを渡す.)
        let lighter = quality == .standard
        let meshes = propMeshes
        let built: [(TerrainMesher.Chunk, MeshData, MeshData?)] = await Task.detached(priority: .userInitiated) {
            data.chunks.map { ch in
                let terrain = TerrainMesher.chunk(world.ground, zMax: ch.zMax, zMin: ch.zMin, splitRock: data.kind != "clouds", uv: uv)
                let instances = lighter ? ch.props.enumerated().filter { $0.offset % 2 == 0 }.map(\.element) : ch.props
                let props = TerrainMesher.props(instances, meshes: meshes)
                let water = data.water.kind == "river" ? TerrainMesher.riverWater(world, zMax: ch.zMax, zMin: ch.zMin) : nil
                return (terrain, props, water)
            }
        }.value
        progress(0.5)

        let rockTexture = try? assets.texture(data.rock, ext: "jpg")
        let atlas = try assets.texture("PropAtlas", ext: "png")
        let propMaterial = Materials.props(atlas, glow: data.kind == "clouds")
        scene.waterNormal = try? assets.texture("Water_Normal", ext: "png", semantic: .normal)
        let waterMaterial = Materials.water(color: data.water.color, normal: scene.waterNormal)

        for (i, (terrain, props, water)) in built.enumerated() {
            let ch = data.chunks[i]
            let chunkEntity = Entity()
            chunkEntity.name = "Chunk_\(i)"
            let groundTex = try assets.texture(ch.texture, ext: "jpg")
            let ground = ModelEntity(mesh: try terrain.ground.meshResource(name: "Ground_\(i)"),
                                     materials: [Materials.ground(groundTex)])
            chunkEntity.addChild(ground)
            if !terrain.rock.isEmpty, let rockTexture {
                chunkEntity.addChild(ModelEntity(mesh: try terrain.rock.meshResource(name: "Rock_\(i)"),
                                                 materials: [Materials.rock(rockTexture)]))
            }
            if !props.isEmpty {
                chunkEntity.addChild(ModelEntity(mesh: try props.meshResource(name: "Props_\(i)"), materials: [propMaterial]))
            }
            if let water, !water.isEmpty {
                let w = ModelEntity(mesh: try water.meshResource(name: "Water_\(i)"), materials: [waterMaterial])
                chunkEntity.addChild(w)
                scene.waterEntities.append(w)
            }
            scene.root.addChild(chunkEntity)
            scene.chunks.append((chunkEntity, ch.zMax, ch.zMin))
            progress(0.5 + 0.3 * Double(i + 1) / Double(built.count))
            await Task.yield()
        }

        // 遠景.
        if let farHF = world.far {
            let lastZ = data.chunks.last?.zMin ?? -2000
            let firstZ = data.chunks.first?.zMax ?? 40
            let farMesh = await Task.detached { TerrainMesher.far(farHF, innerHalfWidth: world.ground.maxX, innerZ: lastZ...firstZ, uv: uv) }.value
            let farTex = try assets.texture(data.far, ext: "jpg")
            var farMat = Materials.ground(farTex)
            farMat.roughness = .init(floatLiteral: 1.0)
            scene.root.addChild(ModelEntity(mesh: try farMesh.meshResource(name: "Far"), materials: [farMat]))
            if data.water.kind == "flat" {
                let sea = TerrainMesher.flatWater(halfWidth: 2400, zMax: data.farZ[0], zMin: data.farZ[1])
                let seaEntity = ModelEntity(mesh: try sea.meshResource(name: "Sea"), materials: [waterMaterial])
                scene.root.addChild(seaEntity)
                scene.waterEntities.append(seaEntity)
            }
        }
        progress(0.85)

        try scene.addRings(assets: assets)
        scene.addUpdrafts(assets: assets)
        try scene.addClouds(assets: assets, quality: quality)
        try scene.addSky(assets: assets)
        progress(1.0)
        return scene
    }

    private func addRings(assets: AssetLibrary) throws {
        // 輪は XY 平面にあり, 穴は Z 方向を向いている(build_courses.py の torus).
        let ringMesh = try assets.mergedMesh("Ring").meshResource(name: "Ring")
        for ring in world.data.rings {
            let e = ModelEntity(mesh: ringMesh, materials: [Materials.ring(boost: ring.isBoost, glow: Self.idleGlow)])
            e.position = ring.position
            e.scale = SIMD3(repeating: ring.r)
            e.orientation = Self.facing(ring.facing)
            root.addChild(e)
            rings.append(RingVisual(entity: e, data: ring))
        }
        let f = world.data.finish
        let finish = ModelEntity(mesh: ringMesh, materials: [Materials.finish(glow: 1.2)])
        finish.position = vec(f.p)
        finish.scale = SIMD3(repeating: f.r)
        finish.orientation = Self.facing(vec(f.f).normalized())
        root.addChild(finish)
        finishEntity = finish
        // ゴールのまわりに, ゆっくり舞うきらきら.
        var sparkle = ParticleEmitterComponent()
        sparkle.emitterShape = .torus
        sparkle.emitterShapeSize = SIMD3(repeating: 1.0)
        sparkle.mainEmitter.birthRate = 40
        sparkle.mainEmitter.lifeSpan = 1.6
        sparkle.mainEmitter.size = 0.025
        sparkle.mainEmitter.color = .constant(.single(UIColor(red: 1, green: 0.9, blue: 0.6, alpha: 1)))
        sparkle.mainEmitter.blendMode = .additive
        sparkle.mainEmitter.opacityCurve = .gradualFadeInOut
        sparkle.speed = 0.05
        if let star = try? assets.texture("FX_Star", ext: "png") { sparkle.mainEmitter.image = star }
        finish.components.set(sparkle)
    }

    private func addUpdrafts(assets: AssetLibrary) {
        let soft = try? assets.texture("FX_Soft", ext: "png")
        for u in world.data.updrafts {
            let height = max(u.top - u.p[1], 8)
            let e = Entity()
            e.position = Vec3(u.p[0], u.p[1] + height / 2, u.p[2])
            var p = ParticleEmitterComponent()
            p.emitterShape = .cylinder
            p.emitterShapeSize = SIMD3(u.r * 0.8, height, u.r * 0.8)
            p.emissionDirection = SIMD3(0, 1, 0)
            p.speed = 3.0
            p.mainEmitter.birthRate = 32
            p.mainEmitter.lifeSpan = 2.8
            p.mainEmitter.size = 0.35
            p.mainEmitter.color = .constant(.single(UIColor(white: 1, alpha: 0.5)))
            p.mainEmitter.opacityCurve = .gradualFadeInOut
            p.mainEmitter.blendMode = .additive
            if let soft { p.mainEmitter.image = soft }
            e.components.set(p)
            e.isEnabled = false
            root.addChild(e)
            updraftEntities.append(e)
        }
    }

    private func addClouds(assets: AssetLibrary, quality: GameSettings.Quality) throws {
        // 夕焼けでは雲も夕日の色に染める.
        let sun = world.data.sun
        cloudTint = sun.elevation < 15 ? UIColor(red: 1.0, green: 0.84, blue: 0.74, alpha: 1) : .white
        let list = quality == .standard ? world.data.clouds.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
            : world.data.clouds
        for c in list {
            let tex = try assets.texture("Cloud_\(c.v % 4)", ext: "png")
            let w = c.w, h = c.w * 320 / 512
            let e = ModelEntity(mesh: .generatePlane(width: w, height: h),
                                materials: [Materials.cloud(tex, tint: cloudTint, opacity: 1)])
            let p = vec(c.p)
            e.position = p
            root.addChild(e)
            clouds.append(CloudVisual(entity: e, texture: tex, position: p, width: w))
        }
    }

    private func addSky(assets: AssetLibrary) throws {
        let dome = try assets.model("SkyDome")
        let tex = try assets.texture(world.data.sky, ext: "png")
        Self.forEachModel(in: dome) { $0.model?.materials = [Materials.sky(tex)] }
        dome.scale = SIMD3(repeating: 2600)
        root.addChild(dome)
        skyDome = dome
    }

    // MARK: - 毎コマ

    func update(camera: Vec3, plane: Vec3, nextRing: Int?, time: Float, dt: Float) {
        // 空のドームはカメラについていく(遠くにあるように見せる).
        skyDome?.position = camera

        // 見える区画だけ表示する(後ろ 200m 〜 前 1000m).
        for c in chunks {
            let visible = c.zMin < camera.z + 200 && c.zMax > camera.z - 1000
            if c.entity.isEnabled != visible { c.entity.isEnabled = visible }
        }

        // 上昇気流の粒は近くのものだけ動かす(見えない所で GPU を使わない).
        for e in updraftEntities {
            let near = abs(e.position.z - camera.z) < 600
            if e.isEnabled != near { e.isEnabled = near }
        }

        // 水を流す(1 秒に 10 回だけ材質を作り直す).
        if time - lastWaterUpdate > 0.1, !waterEntities.isEmpty {
            lastWaterUpdate = time
            let offset = SIMD2<Float>(time * 0.012, time * 0.03)
            let m = Materials.water(color: world.data.water.color, normal: waterNormal, offset: offset)
            for w in waterEntities { w.model?.materials = [m] }
        }

        // リング: 次にねらうリングは強く光る. 取ったリングは広がって消える.
        for i in rings.indices {
            let r = rings[i]
            if let t0 = r.collectedAt {
                let k = (time - t0) / 0.45
                if k >= 1 {
                    if r.entity.isEnabled { r.entity.isEnabled = false }
                } else {
                    r.entity.scale = SIMD3(repeating: r.data.r * (1 + k * 0.6))
                    var m = Materials.ring(boost: r.data.isBoost, glow: 3 * (1 - k))
                    m.blending = .transparent(opacity: .init(floatLiteral: 1 - k))
                    r.entity.model?.materials = [m]
                }
            }
        }
        // 次のリングが変わったら, 前のリングを普通の明るさに戻す. 光の脈打ちは次のリングだけ
        // (全部のリングの材質を毎回作り直さない).
        if nextRing != highlightedRing {
            if let old = highlightedRing, rings.indices.contains(old), rings[old].collectedAt == nil {
                rings[old].entity.model?.materials = [Materials.ring(boost: rings[old].data.isBoost, glow: Self.idleGlow)]
            }
            highlightedRing = nextRing
            lastRingGlow = -1
        }
        if let i = nextRing, rings.indices.contains(i), rings[i].collectedAt == nil, time - lastRingGlow > 0.08 {
            lastRingGlow = time
            rings[i].entity.model?.materials = [Materials.ring(boost: rings[i].data.isBoost, glow: 1.4 + 0.6 * sin(time * 5))]
        }

        // 雲: カメラの方を向く(上下は傾けない). 遠いほど薄くする.
        let fog = world.data.fog
        for i in clouds.indices {
            let c = clouds[i]
            let to = camera - c.position
            c.entity.orientation = simd_quatf(angle: atan2(to.x, to.z), axis: SIMD3(0, 1, 0))
            let dist = to.length
            let fade = 1 - smoothstep(fog.end * 0.9, fog.end * 1.6, dist) * 0.85
            let near = smoothstep(25, 70, dist)    // 目の前の雲は透かす(前が見えなくならないように)
            let opacity = (fade * near * 100).rounded() / 100
            if abs(opacity - c.lastOpacity) > 0.02 {
                clouds[i].lastOpacity = opacity
                c.entity.model?.materials = [Materials.cloud(c.texture, tint: cloudTint, opacity: opacity)]
            }
        }
    }

    /// もう一度遊ぶとき, リングを全部もとに戻す.
    func resetRings() {
        for i in rings.indices {
            rings[i].collectedAt = nil
            let r = rings[i]
            r.entity.isEnabled = true
            r.entity.scale = SIMD3(repeating: r.data.r)
            r.entity.model?.materials = [Materials.ring(boost: r.data.isBoost, glow: Self.idleGlow)]
        }
        highlightedRing = nil
        puffedClouds.removeAll()
    }

    private var puffedClouds: Set<Int> = []

    /// 機体が雲(ビルボード)の中を通ったら, その雲の位置を返す(1 つの雲につき 1 回).
    func cloudHit(at p: Vec3) -> Vec3? {
        for (i, c) in clouds.enumerated() where !puffedClouds.contains(i) {
            let w = c.width
            let d = p - c.position
            let rx = w * 0.32, ry = w * 0.2
            if (d.x * d.x + d.z * d.z) / (rx * rx) + (d.y * d.y) / (ry * ry) < 1 {
                puffedClouds.insert(i)
                return c.position
            }
        }
        return nil
    }

    func collectRing(_ index: Int, time: Float) {
        guard rings.indices.contains(index) else { return }
        rings[index].collectedAt = time
    }

    func ringPosition(_ index: Int) -> Vec3? {
        rings.indices.contains(index) ? rings[index].data.position : nil
    }

    // MARK: - 道具

    /// 輪の穴(Z 方向)を dir に向ける回転.
    static func facing(_ dir: Vec3) -> simd_quatf {
        simd_quatf(from: SIMD3(0, 0, 1), to: simd_normalize(dir))
    }

    static func firstModel(in e: Entity) -> ModelEntity? {
        if let m = e as? ModelEntity, m.model != nil { return m }
        for c in e.children { if let m = firstModel(in: c) { return m } }
        return nil
    }

    static func forEachModel(in e: Entity, _ body: (ModelEntity) -> Void) {
        if let m = e as? ModelEntity, m.model != nil { body(m) }
        for c in e.children { forEachModel(in: c, body) }
    }
}
