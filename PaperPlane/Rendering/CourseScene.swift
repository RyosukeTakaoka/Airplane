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
        /// 形: "gold"(金の輪) / "rainbow" / "hex" / "diamond".
        var style: String { data.shape ?? "gold" }
    }

    struct ItemVisual {
        let entity: ModelEntity
        let position: Vec3
        let lantern: Bool
        var collected = false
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
    private var gateEntities: [ModelEntity] = []
    private var items: [ItemVisual] = []
    private var windEntities: [Entity] = []
    private var rainbowTexture: TextureResource?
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
    /// 光る小物(`Tools/blender/props.py` の GLOW_PROPS と同じ).
    static let glowProps: Set<String> = ["LanternGround"]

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
        let glowNames = Self.glowProps
        let built: [(TerrainMesher.Chunk, MeshData, MeshData, MeshData?)] = await Task.detached(priority: .userInitiated) {
            data.chunks.map { ch in
                let terrain = TerrainMesher.chunk(world.ground, zMax: ch.zMax, zMin: ch.zMin, splitRock: data.kind != "clouds", uv: uv)
                // 障害物の小物(倒れた木・アーチ・氷の柱など)は, かるい画質でも必ず出す.
                let placed: Set<String> = ["Log", "StoneArch", "StoneFloat", "IceSpike"]
                let instances = lighter
                    ? ch.props.enumerated().filter { $0.offset % 2 == 0 || placed.contains($0.element.name) }.map(\.element)
                    : ch.props
                let props = TerrainMesher.props(instances.filter { !glowNames.contains($0.name) }, meshes: meshes)
                let glow = TerrainMesher.props(instances.filter { glowNames.contains($0.name) }, meshes: meshes)
                let water = data.water.kind == "river" ? TerrainMesher.riverWater(world, zMax: ch.zMax, zMin: ch.zMin) : nil
                return (terrain, props, glow, water)
            }
        }.value
        progress(0.5)

        let rockTexture = try? assets.texture(data.rock, ext: "jpg")
        let atlas = try assets.texture("PropAtlas", ext: "png")
        let propMaterial = Materials.props(atlas, glow: data.kind == "clouds")
        let glowMaterial = Materials.propsGlow(atlas)
        scene.waterNormal = try? assets.texture("Water_Normal", ext: "png", semantic: .normal)
        let waterMaterial = Materials.water(color: data.water.color, normal: scene.waterNormal)

        for (i, (terrain, props, glow, water)) in built.enumerated() {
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
            if !glow.isEmpty {
                chunkEntity.addChild(ModelEntity(mesh: try glow.meshResource(name: "Glow_\(i)"), materials: [glowMaterial]))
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
        try scene.addGates(assets: assets)
        try scene.addItems(assets: assets)
        scene.addUpdrafts(assets: assets)
        scene.addWinds(assets: assets)
        try scene.addClouds(assets: assets, quality: quality)
        try scene.addSky(assets: assets)
        progress(1.0)
        return scene
    }

    private func addRings(assets: AssetLibrary) throws {
        // 輪は XY 平面にあり, 穴は Z 方向を向いている(build_courses.py の torus, build_carpet.py の polygon_ring).
        let ringMesh = try assets.mergedMesh("Ring").meshResource(name: "Ring")
        let hexMesh = try? assets.mergedMesh("RingHex").meshResource(name: "RingHex")
        let diamondMesh = try? assets.mergedMesh("RingDiamond").meshResource(name: "RingDiamond")
        rainbowTexture = try? assets.texture("Ring_Rainbow", ext: "png")
        for ring in world.data.rings {
            let style = ring.shape ?? "gold"
            let mesh = style == "hex" ? (hexMesh ?? ringMesh) : style == "diamond" ? (diamondMesh ?? ringMesh) : ringMesh
            let e = ModelEntity(mesh: mesh, materials: [ringMaterial(style: style, boost: ring.isBoost, glow: Self.idleGlow, highlight: false)])
            e.position = ring.position
            e.scale = SIMD3(repeating: ring.r)
            e.orientation = Self.facing(ring.facing)
            root.addChild(e)
            rings.append(RingVisual(entity: e, data: ring))
        }
        // ワープの輪(ワールドの最後): 紫に光り, まわりを光の粒がうずを巻く.
        let f = world.data.finish
        let finish = ModelEntity(mesh: ringMesh, materials: [Materials.checkpointGate(glow: 2.2, warp: true)])
        finish.position = vec(f.p)
        finish.scale = SIMD3(repeating: f.r)
        finish.orientation = Self.facing(vec(f.f).normalized())
        root.addChild(finish)
        finishEntity = finish
        var sparkle = ParticleEmitterComponent()
        sparkle.emitterShape = .torus
        sparkle.emitterShapeSize = SIMD3(repeating: 1.0)
        sparkle.mainEmitter.birthRate = 90
        sparkle.mainEmitter.lifeSpan = 1.8
        sparkle.mainEmitter.size = 0.035
        sparkle.mainEmitter.color = .evolving(start: .single(UIColor(red: 0.95, green: 0.8, blue: 1, alpha: 1)),
                                              end: .single(UIColor(red: 0.6, green: 0.8, blue: 1, alpha: 0)))
        sparkle.mainEmitter.blendMode = .additive
        sparkle.mainEmitter.opacityCurve = .gradualFadeInOut
        sparkle.mainEmitter.spreadingAngle = 0.4
        sparkle.speed = 0.12
        if let star = try? assets.texture("FX_Star", ext: "png") { sparkle.mainEmitter.image = star }
        finish.components.set(sparkle)
    }

    /// 輪の材質(形・ブースト・光り方).
    private func ringMaterial(style: String, boost: Bool, glow: Float, highlight: Bool) -> RealityKit.Material {
        if boost { return Materials.ring(boost: true, glow: glow) }
        switch style {
        case "rainbow":
            if let t = rainbowTexture { return Materials.rainbowRing(t, glow: glow) }
            return Materials.ring(boost: false, glow: glow)
        case "hex", "diamond":
            return Materials.lightGate(highlight: highlight)
        default:
            return Materials.ring(boost: false, glow: glow)
        }
    }

    /// 区間の境目のチェックポイントのゲート(緑の大きな輪).
    private func addGates(assets: AssetLibrary) throws {
        let ringMesh = try assets.mergedMesh("Ring").meshResource(name: "GateRing")
        for g in world.data.gates ?? [] {
            let e = ModelEntity(mesh: ringMesh, materials: [Materials.checkpointGate(glow: 1.6, warp: false)])
            e.position = vec(g.p)
            e.scale = SIMD3(repeating: g.r)
            e.orientation = Self.facing(vec(g.f).normalized())
            var p = ParticleEmitterComponent()
            p.emitterShape = .torus
            p.emitterShapeSize = SIMD3(repeating: 1.0)
            p.mainEmitter.birthRate = 30
            p.mainEmitter.lifeSpan = 1.4
            p.mainEmitter.size = 0.03
            p.mainEmitter.color = .constant(.single(UIColor(red: 0.6, green: 1, blue: 0.85, alpha: 1)))
            p.mainEmitter.blendMode = .additive
            p.mainEmitter.opacityCurve = .gradualFadeInOut
            p.speed = 0.06
            if let star = try? assets.texture("FX_Star", ext: "png") { p.mainEmitter.image = star }
            e.components.set(p)
            root.addChild(e)
            gateEntities.append(e)
        }
    }

    /// 集めるもの: 宝石(くるくる回る)と, 夜の森の灯り(ふわふわ浮く).
    private func addItems(assets: AssetLibrary) throws {
        guard let list = world.data.collectibles, !list.isEmpty else { return }
        let gemMesh = try? assets.mergedMesh("Gem").meshResource(name: "Gem")
        let lanternMesh = try? assets.mergedMesh("Lantern").meshResource(name: "Lantern")
        let soft = try? assets.texture("FX_Soft", ext: "png")
        let gemColor = Self.gemColor(for: world.data.kind)
        for c in list {
            let lantern = c.kind == "lantern"
            guard let mesh = lantern ? lanternMesh : gemMesh else { continue }
            let e = ModelEntity(mesh: mesh, materials: [lantern ? Materials.lantern() : Materials.gem(color: gemColor)])
            e.position = c.position
            e.scale = SIMD3(repeating: lantern ? 0.9 : 0.85)
            // まわりの光(ふんわりした光の粒を 1 つ置く).
            let halo = ModelEntity(mesh: .generatePlane(width: lantern ? 3.2 : 2.2, height: lantern ? 3.2 : 2.2),
                                   materials: [Materials.overlay(soft, color: lantern ? UIColor(red: 1, green: 0.66, blue: 0.3, alpha: 1)
                                                                           : gemColor, opacity: 0.5)])
            halo.name = "Halo"
            e.addChild(halo)
            root.addChild(e)
            items.append(ItemVisual(entity: e, position: c.position, lantern: lantern))
        }
    }

    static func gemColor(for kind: String) -> UIColor {
        switch kind {
        case "lake", "savanna": return UIColor(red: 0.45, green: 1.0, blue: 0.65, alpha: 1)
        case "hills", "icecanyon", "valley": return UIColor(red: 0.95, green: 0.45, blue: 0.85, alpha: 1)
        case "meadow": return UIColor(red: 1.0, green: 0.85, blue: 0.3, alpha: 1)
        default: return UIColor(red: 0.35, green: 0.9, blue: 1.0, alpha: 1)
        }
    }

    /// 横風の場所: 風の向きに流れる白い筋.
    func addWinds(assets: AssetLibrary) {
        guard let zones = world.data.winds else { return }
        let streak = try? assets.texture("FX_Streak", ext: "png")
        for zone in zones {
            let mid = (zone.z0 + zone.z1) / 2
            let p = world.pathPoint(z: mid)
            let e = Entity()
            e.position = Vec3(p.x, p.waterY + 18, mid)
            var em = ParticleEmitterComponent()
            em.emitterShape = .box
            em.emitterShapeSize = SIMD3(90, 30, abs(zone.z1 - zone.z0))
            let dir = vec(zone.v).normalized()
            em.emissionDirection = dir
            em.speed = vec(zone.v).length * 3
            em.mainEmitter.birthRate = 160
            em.mainEmitter.lifeSpan = 1.6
            em.mainEmitter.size = 0.12
            em.mainEmitter.stretchFactor = 18
            em.mainEmitter.color = .constant(.single(UIColor(white: 1, alpha: 0.45)))
            em.mainEmitter.opacityCurve = .gradualFadeInOut
            em.mainEmitter.blendMode = .additive
            if let streak { em.mainEmitter.image = streak }
            e.components.set(em)
            e.isEnabled = false
            root.addChild(e)
            windEntities.append(e)
        }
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
            // 夜の森の上昇気流は, 緑の光の柱(参考画像 04).
            let night = world.data.ambientFX == "fireflies"
            p.mainEmitter.color = .constant(.single(night ? UIColor(red: 0.45, green: 1.0, blue: 0.55, alpha: 0.75)
                                                         : UIColor(white: 1, alpha: 0.5)))
            if night {
                p.mainEmitter.birthRate = 70
                p.mainEmitter.size = 0.28
            }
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
        if world.data.ambientFX == "fireflies" {
            // 夜: 雲は月あかりの青い灰色.
            cloudTint = UIColor(red: 0.30, green: 0.35, blue: 0.52, alpha: 1)
        }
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

    func update(camera: Vec3, plane: Vec3, nextRing: Int?, time: Float, courseTime: Float, dt: Float) {
        // 空のドームはカメラについていく(遠くにあるように見せる).
        skyDome?.position = camera

        // 見える区画だけ表示する(後ろ 200m 〜 前 1000m).
        for c in chunks {
            let visible = c.zMin < camera.z + 200 && c.zMax > camera.z - 1000
            if c.entity.isEnabled != visible { c.entity.isEnabled = visible }
        }

        // 動くゲート: ルールと同じ時刻・同じ式で動かす(見た目と判定がずれない).
        for r in rings where r.data.move != nil && r.collectedAt == nil {
            r.entity.position = r.data.position(at: courseTime)
        }

        // 集めるもの: 宝石は回り, 灯りはふわふわ浮く. 光の板はカメラを向く.
        for (i, item) in items.enumerated() where !item.collected {
            guard abs(item.position.z - camera.z) < 700 else {
                if item.entity.isEnabled { item.entity.isEnabled = false }
                continue
            }
            if !item.entity.isEnabled { item.entity.isEnabled = true }
            let bob = sin(time * 1.6 + Float(i)) * (item.lantern ? 0.35 : 0.2)
            item.entity.position = item.position + Vec3(0, bob, 0)
            let spin = simd_quatf(angle: item.lantern ? sin(time * 0.7 + Float(i)) * 0.2 : time * 2.0 + Float(i),
                                  axis: SIMD3(0, 1, 0))
            item.entity.orientation = spin
            if let halo = item.entity.children.first(where: { $0.name == "Halo" }) {
                let to = camera - item.entity.position
                halo.orientation = spin.inverse * simd_quatf(angle: atan2(to.x, to.z), axis: SIMD3(0, 1, 0))
            }
        }

        // 横風の筋: 近いものだけ.
        for e in windEntities {
            let near = abs(e.position.z - camera.z) < 500
            if e.isEnabled != near { e.isEnabled = near }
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
                    if r.style == "hex" || r.style == "diamond" {
                        var m = Materials.lightGate(highlight: true)
                        m.blending = .transparent(opacity: .init(floatLiteral: 1 - k))
                        r.entity.model?.materials = [m]
                    } else {
                        var m = Materials.ring(boost: r.data.isBoost, glow: 3 * (1 - k))
                        m.blending = .transparent(opacity: .init(floatLiteral: 1 - k))
                        r.entity.model?.materials = [m]
                    }
                }
            }
        }
        // 次のリングが変わったら, 前のリングを普通の明るさに戻す. 光の脈打ちは次のリングだけ
        // (全部のリングの材質を毎回作り直さない).
        if nextRing != highlightedRing {
            if let old = highlightedRing, rings.indices.contains(old), rings[old].collectedAt == nil {
                rings[old].entity.model?.materials = [ringMaterial(style: rings[old].style, boost: rings[old].data.isBoost,
                                                                    glow: Self.idleGlow, highlight: false)]
            }
            highlightedRing = nextRing
            lastRingGlow = -1
        }
        if let i = nextRing, rings.indices.contains(i), rings[i].collectedAt == nil, time - lastRingGlow > 0.08 {
            lastRingGlow = time
            rings[i].entity.model?.materials = [ringMaterial(style: rings[i].style, boost: rings[i].data.isBoost,
                                                              glow: 1.4 + 0.6 * sin(time * 5), highlight: true)]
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

    /// ルールの状態に見た目を合わせる(チェックポイントからやり直すとき・続きから遊ぶとき).
    func sync(rings isCollected: (Int) -> Bool, collected: Set<Int>, passedGates: Int) {
        for i in rings.indices {
            let got = isCollected(i)
            rings[i].collectedAt = got ? -100 : nil
            let r = rings[i]
            r.entity.isEnabled = !got
            r.entity.scale = SIMD3(repeating: r.data.r)
            r.entity.model?.materials = [ringMaterial(style: r.style, boost: r.data.isBoost, glow: Self.idleGlow, highlight: false)]
        }
        for i in items.indices {
            items[i].collected = collected.contains(i)
            items[i].entity.isEnabled = !items[i].collected
        }
        for (i, g) in gateEntities.enumerated() {
            g.model?.materials = [Materials.checkpointGate(glow: i < passedGates ? 0.5 : 1.6, warp: false)]
        }
        highlightedRing = nil
        puffedClouds.removeAll()
    }

    /// 集めた. その位置を返す(光のはじけを出すため).
    func collect(_ index: Int) -> Vec3? {
        guard items.indices.contains(index), !items[index].collected else { return nil }
        items[index].collected = true
        items[index].entity.isEnabled = false
        return items[index].entity.position
    }

    /// チェックポイントのゲートを通った: 光を弱くする.
    func passGate(_ index: Int) -> Vec3? {
        guard gateEntities.indices.contains(index) else { return nil }
        gateEntities[index].model?.materials = [Materials.checkpointGate(glow: 0.5, warp: false)]
        return gateEntities[index].position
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
        rings.indices.contains(index) ? rings[index].entity.position : nil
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
