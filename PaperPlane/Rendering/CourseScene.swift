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

    /// 動く敵(鳥・雪玉)と, ゲームらしい仕掛け(魔法のかべ・上下するブロック・鉄球). wings は鳥のつばさ(はばたかせる).
    struct MoverVisual {
        enum Kind { case bird, roller, still, spin, swing, pulse, tumble }
        let entity: Entity
        let wings: [ModelEntity]
        let data: CourseData.Obstacle
        /// bird: 進む向きを向いて, はばたく. roller: 転がる(雪玉・鉄球). still: 向きは変えない(かべ・ブロック).
        /// spin / swing / pulse / tumble: ワールドの仕掛け(`HazardVisuals.swift`).
        let kind: Kind
    }
    private var movers: [MoverVisual] = []
    /// 景色の中のキャラクター(ゴールの手前で待つ石油王).
    private var characters: [(entity: Entity, data: CourseData.Character)] = []
    private var waterfallEntities: [Entity] = []
    private var vortexEntities: [Entity] = []
    private var avalanche: Entity?
    /// 道のはしの魔法のかべ(左・右). 近づいたときだけ光って見える.
    private var sideWalls: [ModelEntity] = []
    /// 曲がり角の矢印の看板(z と一緒に. 遠いものは消す).
    private var arrowSigns: [(entity: Entity, z: Float)] = []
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
                let placed: Set<String> = ["Log", "StoneArch", "StoneFloat", "IceSpike", "CampusHallLong", "CampusHallShort",
                                             "ClockTower", "TreeMeta", "ClassroomWing", "CourtyardWing"]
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
        scene.addHazards(assets: assets)
        scene.addCharacters(assets: assets)
        scene.addSideWalls()
        scene.addArrowSigns()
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

    /// 動く敵と自然の仕掛け: 鳥・雪玉・滝・つむじ風・雪崩.
    func addHazards(assets: AssetLibrary) {
        let soft = try? assets.texture("FX_Soft", ext: "png")
        let kind = world.data.kind
        // 鳥: 体とつばさ(つばさは付け根を軸に, はばたかせる).
        let parts = (try? assets.namedMeshes("Bird")) ?? []
        func mesh(_ key: String) -> MeshResource? {
            guard let m = parts.first(where: { $0.0.contains(key) })?.1 else { return nil }
            return try? MeshData(positions: m.positions, normals: m.normals, uvs: m.uvs, indices: m.indices)
                .meshResource(name: "Bird_\(key)")
        }
        let body = mesh("Body"), wingL = mesh("WingL"), wingR = mesh("WingR")
        var feather = PhysicallyBasedMaterial()
        let birdColor: UIColor = kind == "coast" ? UIColor(white: 0.96, alpha: 1)
            : kind == "forest" ? UIColor(red: 0.30, green: 0.32, blue: 0.42, alpha: 1)
            : kind == "clouds" ? UIColor(red: 0.35, green: 0.38, blue: 0.48, alpha: 1)
            : UIColor(red: 0.50, green: 0.36, blue: 0.28, alpha: 1)
        feather.baseColor = .init(tint: birdColor)
        feather.roughness = .init(floatLiteral: 0.8)
        feather.faceCulling = .none
        var snow = PhysicallyBasedMaterial()
        // 転がるもの: 雪の谷では雪玉(白), グランドキャニオン(kind = "icecanyon")では赤茶色の岩.
        snow.baseColor = .init(tint: kind == "icecanyon" ? UIColor(red: 0.62, green: 0.38, blue: 0.26, alpha: 1) : .white)
        snow.roughness = .init(floatLiteral: 0.95)
        var builtGroups = Set<Int>()
        for o in world.data.obstacles {
            switch o.model {
            case "bird":
                guard let body else { continue }
                let e = Entity()
                e.addChild(ModelEntity(mesh: body, materials: [feather]))
                var wings: [ModelEntity] = []
                for (m, x) in [(wingL, Float(-0.12)), (wingR, Float(0.12))] {
                    guard let m else { continue }
                    let w = ModelEntity(mesh: m, materials: [feather])
                    w.position = SIMD3(x, 0.04, 0)
                    e.addChild(w)
                    wings.append(w)
                }
                e.scale = SIMD3(repeating: 1.7)
                root.addChild(e)
                movers.append(MoverVisual(entity: e, wings: wings, data: o, kind: .bird))
            case "snowball":
                let e = ModelEntity(mesh: .generateSphere(radius: o.r), materials: [snow])
                root.addChild(e)
                // 上から何度も落ちてくる雪玉(落石)は, 落ちながら回る. 横に転がるものは転がる.
                movers.append(MoverVisual(entity: e, wings: [], data: o, kind: o.move?.kind == "saw" ? .tumble : .roller))
            case "wall", "crusher", "ironball":
                let e = o.model == "wall" ? Self.magicWall(o) : o.model == "crusher" ? Self.crusher(o) : Self.ironBall(o)
                e.position = o.position(at: 0)
                root.addChild(e)
                movers.append(MoverVisual(entity: e, wings: [], data: o, kind: o.model == "ironball" ? .roller : .still))
            case "windmill", "blade", "swinglog", "crane", "mine", "balloon", "tether", "lavaball", "fallrock",
                 "gondola", "lightning":
                addThemed(o, groups: &builtGroups)
            default:
                break
            }
        }
        // 滝: 上から落ちる水の粒の幕と, 下のしぶき.
        for u in world.data.updrafts where u.kind == "waterfall" {
            let h = max(u.top - u.p[1], 10)
            let e = Entity()
            e.position = Vec3(u.p[0], u.p[1] + h / 2, u.p[2])
            var p = ParticleEmitterComponent()
            p.emitterShape = .box
            p.emitterShapeSize = SIMD3(u.r * 1.6, h, u.r * 0.6)
            p.emissionDirection = SIMD3(0, -1, 0)
            p.speed = 16
            p.mainEmitter.birthRate = 900
            p.mainEmitter.lifeSpan = 1.2
            p.mainEmitter.size = 0.55
            p.mainEmitter.stretchFactor = 4
            p.mainEmitter.color = .constant(.single(UIColor(red: 0.88, green: 0.96, blue: 1.0, alpha: 0.55)))
            p.mainEmitter.opacityCurve = .gradualFadeInOut
            if let soft { p.mainEmitter.image = soft }
            e.components.set(p)
            let mist = Entity()
            mist.position = SIMD3(0, -h / 2 + 1, 0)
            var m = ParticleEmitterComponent()
            m.emitterShape = .sphere
            m.emitterShapeSize = SIMD3(repeating: u.r)
            m.speed = 1.5
            m.mainEmitter.birthRate = 70
            m.mainEmitter.lifeSpan = 2.2
            m.mainEmitter.size = 2.6
            m.mainEmitter.color = .constant(.single(UIColor(white: 1, alpha: 0.35)))
            m.mainEmitter.opacityCurve = .gradualFadeInOut
            if let soft { m.mainEmitter.image = soft }
            mist.components.set(m)
            e.addChild(mist)
            e.isEnabled = false
            root.addChild(e)
            waterfallEntities.append(e)
        }
        // つむじ風: くるくる回る砂(雪・雲)のうず. 入れ物ごと回して, うずに見せる.
        let dust: UIColor = kind == "savanna" ? UIColor(red: 0.92, green: 0.78, blue: 0.52, alpha: 0.6)
            : kind == "clouds" ? UIColor(red: 0.70, green: 0.76, blue: 0.90, alpha: 0.65)
            : UIColor(white: 1, alpha: 0.6)
        for u in world.data.updrafts where u.kind == "vortex" {
            let h = max(u.top - u.p[1], 12)
            let e = Entity()
            e.position = Vec3(u.p[0], u.p[1] + h / 2, u.p[2])
            for (k, ring) in [(0, Float(0.5)), (1, Float(1.0))] {
                let layer = Entity()
                var p = ParticleEmitterComponent()
                p.emitterShape = .cylinder
                p.emitterShapeSize = SIMD3(u.r * ring * 1.4, h, u.r * ring * 1.4)
                p.emissionDirection = SIMD3(1, 0.45, 0)
                p.speed = 7
                p.mainEmitter.birthRate = k == 0 ? 160 : 220
                p.mainEmitter.lifeSpan = 1.8
                p.mainEmitter.size = k == 0 ? 0.5 : 0.9
                p.mainEmitter.color = .constant(.single(dust))
                p.mainEmitter.opacityCurve = .gradualFadeInOut
                if let soft { p.mainEmitter.image = soft }
                layer.components.set(p)
                e.addChild(layer)
            }
            e.isEnabled = false
            root.addChild(e)
            vortexEntities.append(e)
        }
        // 雪崩: 雪けむりの大きな壁. 追いかけてくる区間だけ, 後ろに見える.
        if world.data.sectionList.contains(where: { $0.boss?.chaser != nil }) {
            let e = Entity()
            var p = ParticleEmitterComponent()
            p.emitterShape = .box
            p.emitterShapeSize = SIMD3(160, 50, 16)
            p.emissionDirection = SIMD3(0, 0.3, -1)
            p.speed = 5
            p.mainEmitter.birthRate = 1400
            p.mainEmitter.lifeSpan = 2.6
            p.mainEmitter.size = 4.5
            p.mainEmitter.color = .constant(.single(UIColor(red: 0.95, green: 0.97, blue: 1.0, alpha: 0.8)))
            p.mainEmitter.opacityCurve = .gradualFadeInOut
            if let soft { p.mainEmitter.image = soft }
            e.components.set(p)
            var wall = UnlitMaterial()
            wall.color = .init(tint: UIColor(red: 0.93, green: 0.96, blue: 1.0, alpha: 1))
            wall.blending = .transparent(opacity: .init(floatLiteral: 0.85))
            let plane = ModelEntity(mesh: .generatePlane(width: 320, height: 110), materials: [wall])
            plane.position = SIMD3(0, 10, 14)
            e.addChild(plane)
            e.isEnabled = false
            root.addChild(e)
            avalanche = e
        }
    }

    /// ワールドの景色に合わせた仕掛けを 1 つ置く(見た目は `HazardVisuals.swift`).
    /// 止まっている部品(風車の塔・クレーン・ゴンドラの綱・溶岩の吹き出し口)は, 同じ仕掛けで 1 回だけ作る.
    private func addThemed(_ o: CourseData.Obstacle, groups: inout Set<Int>) {
        let e: Entity
        let kind: MoverVisual.Kind
        switch o.model {
        case "windmill":
            e = Self.windmillTower(o)
            e.position = vec(o.p)
            kind = .still
        case "blade":
            e = Self.windmillBlade(o)
            kind = .spin
        case "swinglog":
            e = Self.swingLog(o)
            kind = .swing
        case "crane":
            e = Self.craneLoad(o)
            kind = .swing
            root.addChild(Self.craneFrame(o, world: world))
        case "mine":
            e = Self.mine(o)
            kind = .still
        case "balloon":
            e = Self.balloon(o)
            kind = .still
        case "tether":
            e = Self.tether(o)
            kind = .still
        case "lavaball":
            e = Self.lavaBall(o)
            kind = .tumble
            root.addChild(Self.lavaVent(o))
        case "fallrock":
            e = Self.fallRock(o)
            kind = .tumble
        case "gondola":
            e = Self.gondola(o)
            kind = .still
            if let g = o.group, !groups.contains(g) {
                groups.insert(g)
                root.addChild(Self.ropeway(o, world: world))
            }
        case "lightning":
            e = Self.lightning(o)
            e.position = vec(o.p)
            kind = .pulse
        default:
            return
        }
        if kind == .still || kind == .tumble { e.position = o.position(at: 0) }
        root.addChild(e)
        movers.append(MoverVisual(entity: e, wings: [], data: o, kind: kind))
    }

    // MARK: - ゲームらしい仕掛け(見た目)

    /// 箱の横の向き b = [x, z] を, Y のまわりの回転にする(箱の X が b を向く).
    static func yaw(of o: CourseData.Obstacle) -> simd_quatf {
        let bx = o.b?.first ?? 1, bz = (o.b?.count ?? 0) > 1 ? o.b![1] : 0
        return simd_quatf(angle: atan2(-bz, bx), axis: SIMD3(0, 1, 0))
    }

    /// 魔法のかべ: うすく光る半とうめいの板と, 光るふち(すき間の側がよく見えるように).
    /// 当たり判定(`CourseData.Obstacle` の box)と同じ大きさ: はば 2a[0]・高さ bottom〜top.
    static func magicWall(_ o: CourseData.Obstacle) -> Entity {
        let hw = o.a?.first ?? o.r
        let bottom = o.bottom ?? (o.p[1] - 6)
        let h = max(o.top - bottom, 1)
        let midY = (o.top + bottom) / 2 - o.p[1]
        let e = Entity()
        e.orientation = yaw(of: o)
        var panel = UnlitMaterial()
        panel.color = .init(tint: UIColor(red: 0.62, green: 0.38, blue: 1.0, alpha: 1))
        panel.blending = .transparent(opacity: .init(floatLiteral: 0.38))
        panel.faceCulling = .none
        let board = ModelEntity(mesh: .generateBox(size: SIMD3(hw * 2, h, 0.3)), materials: [panel])
        board.position = SIMD3(0, midY, 0)
        e.addChild(board)
        // ふち: 両はしの柱と, 上の横木(明るい金色).
        var edge = UnlitMaterial()
        edge.color = .init(tint: UIColor(red: 1.0, green: 0.86, blue: 0.45, alpha: 1))
        for x in [-hw, hw] {
            let post = ModelEntity(mesh: .generateBox(size: SIMD3(0.7, h, 0.7)), materials: [edge])
            post.position = SIMD3(x, midY, 0)
            e.addChild(post)
        }
        let beam = ModelEntity(mesh: .generateBox(size: SIMD3(hw * 2, 0.5, 0.5)), materials: [edge])
        beam.position = SIMD3(0, o.top - o.p[1], 0)
        e.addChild(beam)
        // 板の模様: 横の光る線を何本か(遠くからでも「かべ」と分かるように).
        var line = UnlitMaterial()
        line.color = .init(tint: UIColor(red: 0.85, green: 0.72, blue: 1.0, alpha: 1))
        line.blending = .transparent(opacity: .init(floatLiteral: 0.7))
        var y = bottom - o.p[1] + 4
        while y < o.top - o.p[1] - 2 {
            let l = ModelEntity(mesh: .generateBox(size: SIMD3(hw * 2, 0.18, 0.35)), materials: [line])
            l.position = SIMD3(0, y, 0)
            e.addChild(l)
            y += 4.5
        }
        return e
    }

    /// 上下する大きな石のブロック. まん中に, 気をつけての赤い光の帯.
    static func crusher(_ o: CourseData.Obstacle) -> Entity {
        let hw = o.a?.first ?? o.r, hd = (o.a?.count ?? 0) > 1 ? o.a![1] : hw
        let bottom = o.bottom ?? (o.p[1] - hw)
        let h = max(o.top - bottom, 1)
        let e = Entity()
        e.orientation = yaw(of: o)
        var stone = PhysicallyBasedMaterial()
        stone.baseColor = .init(tint: UIColor(red: 0.52, green: 0.50, blue: 0.47, alpha: 1))
        stone.roughness = .init(floatLiteral: 0.92)
        let block = ModelEntity(mesh: .generateBox(size: SIMD3(hw * 2, h, hd * 2), cornerRadius: 0.5), materials: [stone])
        block.position = SIMD3(0, (o.top + bottom) / 2 - o.p[1], 0)
        e.addChild(block)
        var glow = UnlitMaterial()
        glow.color = .init(tint: UIColor(red: 1.0, green: 0.35, blue: 0.2, alpha: 1))
        let band = ModelEntity(mesh: .generateBox(size: SIMD3(hw * 2 + 0.2, 0.6, hd * 2 + 0.2)), materials: [glow])
        band.position = block.position
        e.addChild(band)
        // 上と下のとげ(4 つずつ).
        var dark = PhysicallyBasedMaterial()
        dark.baseColor = .init(tint: UIColor(white: 0.22, alpha: 1))
        dark.metallic = .init(floatLiteral: 0.7)
        dark.roughness = .init(floatLiteral: 0.45)
        let spike = MeshResource.generateCone(height: 1.6, radius: 0.7)
        for sy: Float in [-1, 1] {
            for (sx, sz) in [(-1, -1), (-1, 1), (1, -1), (1, 1)] as [(Float, Float)] {
                let c = ModelEntity(mesh: spike, materials: [dark])
                c.position = block.position + SIMD3(sx * hw * 0.5, sy * (h / 2 + 0.7), sz * hd * 0.5)
                if sy < 0 { c.orientation = simd_quatf(angle: .pi, axis: SIMD3(1, 0, 0)) }
                e.addChild(c)
            }
        }
        return e
    }

    /// 左右にゆれる鉄球: 黒い金属の玉と, 光る帯.
    static func ironBall(_ o: CourseData.Obstacle) -> Entity {
        var metal = PhysicallyBasedMaterial()
        metal.baseColor = .init(tint: UIColor(red: 0.20, green: 0.21, blue: 0.24, alpha: 1))
        metal.metallic = .init(floatLiteral: 0.9)
        metal.roughness = .init(floatLiteral: 0.35)
        let ball = ModelEntity(mesh: .generateSphere(radius: o.r), materials: [metal])
        var glow = UnlitMaterial()
        glow.color = .init(tint: UIColor(red: 1.0, green: 0.62, blue: 0.2, alpha: 1))
        let band = ModelEntity(mesh: .generateCylinder(height: 0.45, radius: o.r * 1.02), materials: [glow])
        band.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3(1, 0, 0))
        ball.addChild(band)
        return ball
    }

    /// 道のはしの魔法のかべ(`CourseData.laneHalfWidth`). ふだんは見えず, じゅうたんが近づくと光る.
    func addSideWalls() {
        guard world.data.laneHalfWidth != nil else { return }
        var m = UnlitMaterial()
        m.color = .init(tint: UIColor(red: 0.55, green: 0.90, blue: 1.0, alpha: 1))   // 水色: 当たると失敗する紫の「魔法のかべ」と見分ける(こちらは押しもどされるだけ)
        m.blending = .transparent(opacity: .init(floatLiteral: 0.55))
        m.faceCulling = .none
        let mesh = MeshResource.generateBox(size: SIMD3(0.3, 46, 140))
        for _ in 0..<2 {
            let e = ModelEntity(mesh: mesh, materials: [m])
            e.components.set(OpacityComponent(opacity: 0))
            e.isEnabled = false
            root.addChild(e)
            sideWalls.append(e)
        }
    }

    /// 曲がり角の矢印の看板(`CourseData.arrows`). 黒い板に, 光る黄色の「>>>」. 道の向きの正面を向く.
    func addArrowSigns() {
        guard let list = world.data.arrows, !list.isEmpty else { return }
        var board = UnlitMaterial()
        board.color = .init(tint: UIColor(white: 0.08, alpha: 1))
        var chev = UnlitMaterial()
        chev.color = .init(tint: UIColor(red: 1.0, green: 0.85, blue: 0.1, alpha: 1))
        let boardMesh = MeshResource.generateBox(size: SIMD3(9, 3.6, 0.3), cornerRadius: 0.3)
        let bar = MeshResource.generateBox(size: SIMD3(0.55, 2.0, 0.2))
        for a in list where a.count >= 4 {
            let p = Vec3(a[0], a[1], a[2]), turn: Float = a[3] >= 0 ? 1 : -1
            let e = Entity()
            e.position = p
            // 道の向き(少し先へ向かう向き)の正面を向ける. 板の +Z が, 飛んでくる人の方.
            let ahead = world.pathPoint(z: p.z - 5).x - world.pathPoint(z: p.z + 5).x
            e.orientation = Self.facing(horizontal: Vec3(ahead, 0, -10))
            e.addChild(ModelEntity(mesh: boardMesh, materials: [board]))
            for k in -1...1 {
                // 「>」1 つ = 2 本の棒を ±45° に組む. turn が -1 なら左向き「<」.
                for (dy, ang) in [(Float(0.48), Float.pi / 4), (Float(-0.48), -Float.pi / 4)] {
                    let b = ModelEntity(mesh: bar, materials: [chev])
                    b.position = SIMD3(Float(k) * 2.4 * turn, dy, 0.2)
                    b.orientation = simd_quatf(angle: ang * turn, axis: SIMD3(0, 0, 1))
                    e.addChild(b)
                }
            }
            // 支柱(地面まで).
            let ground = world.surfaceHeight(x: p.x, z: p.z)
            let h = max(p.y - 1.8 - ground, 0.5)
            let pole = ModelEntity(mesh: .generateBox(size: SIMD3(0.4, h, 0.4)), materials: [board])
            pole.position = SIMD3(0, -1.8 - h / 2, -0.2)
            e.addChild(pole)
            e.isEnabled = false
            root.addChild(e)
            arrowSigns.append((e, p.z))
        }
    }

    /// 道のはしのかべを, じゅうたんのそばに置き, 近いほど濃く光らせる.
    private func updateSideWalls(plane: Vec3) {
        guard let half = world.data.laneHalfWidth, sideWalls.count == 2 else { return }
        let z = plane.z - 25
        let mid = world.pathPoint(z: z).x
        let ahead = world.pathPoint(z: z - 5).x
        let yaw = atan2(-(ahead - mid), 5)               // 道の向きにそろえる
        let off = plane.x - world.pathPoint(z: plane.z).x
        for (k, side) in [Float(-1), 1].enumerated() {
            let near = smoothstep(half - 9, half - 0.5, off * side)
            let e = sideWalls[k]
            if near < 0.02 {
                if e.isEnabled { e.isEnabled = false }
                continue
            }
            if !e.isEnabled { e.isEnabled = true }
            e.position = Vec3(mid + side * half, plane.y, z)
            e.orientation = simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0))
            e.components.set(OpacityComponent(opacity: near * 0.85))
        }
    }

    /// 景色の中のキャラクター(`CourseData.characters`). モデルが無ければ何も出さない.
    func addCharacters(assets: AssetLibrary) {
        for c in world.data.characters ?? [] {
            guard let e = try? assets.model(c.model) else { continue }
            e.scale = SIMD3(repeating: c.scale)
            e.position = vec(c.p)
            e.orientation = simd_quatf(angle: c.yaw, axis: SIMD3(0, 1, 0))
            root.addChild(e)
            characters.append((e, c))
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
        dome.scale = SIMD3(repeating: world.data.fog.skyRadius)
        root.addChild(dome)
        skyDome = dome
    }

    // MARK: - 毎コマ

    func update(camera: Vec3, plane: Vec3, nextRing: Int?, time: Float, courseTime: Float, chaserZ: Float?, dt: Float) {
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

        // 動く敵: ルールと同じ時刻・同じ式で動かす. 鳥ははばたき, 雪玉は転がる.
        for (i, m) in movers.enumerated() {
            let near = abs(m.data.p[2] - camera.z) < 650
            if m.entity.isEnabled != near { m.entity.isEnabled = near }
            guard near else { continue }
            switch m.kind {
            case .spin:
                m.entity.position = vec(m.data.p)
                if let mv = m.data.move {
                    m.entity.orientation = simd_quatf(angle: mv.angle(at: courseTime), axis: vec(mv.d).normalized(or: .forward))
                }
                continue
            case .swing:
                guard let mv = m.data.move else { continue }
                m.entity.position = vec(m.data.p) + Vec3(0, Self.swingLength(m.data), 0)
                let axis = vec(mv.d).normalized(or: .right).cross(.up).normalized(or: .forward)
                m.entity.orientation = simd_quatf(angle: mv.swingAngle(at: courseTime), axis: axis)
                continue
            case .pulse:
                // 稲妻の柱は左右に動く(ルールと同じ時刻・同じ式で).
                m.entity.position = m.data.position(at: courseTime)
                if let pulse = m.data.pulse { Self.updateLightning(m.entity, pulse: pulse, time: courseTime, wallTime: time) }
                continue
            case .tumble:
                m.entity.position = m.data.position(at: courseTime)
                if let mv = m.data.move {
                    // 動きの始め(下から出る・上から落ちはじめる所)は小さく.
                    let turns = courseTime / max(mv.period, 0.1) + mv.phase / (2 * .pi)
                    let u = turns - turns.rounded(.down)
                    m.entity.scale = SIMD3(repeating: min(1, u / 0.08))
                    m.entity.orientation = simd_quatf(angle: courseTime * 2.2 + Float(i), axis: simd_normalize(SIMD3(1, 0.4, 0.3)))
                }
                continue
            default:
                break
            }
            m.entity.position = m.data.position(at: courseTime)
            guard let mv = m.data.move else { continue }
            let dir = vec(mv.d).normalized()
            let angle = courseTime * 2 * .pi / max(mv.period, 0.1) + mv.phase
            let moving = cos(angle) >= 0 ? dir : -dir
            switch m.kind {
            case .bird:
                m.entity.orientation = simd_quatf(from: SIMD3(0, 0, -1), to: simd_normalize(moving.horizontal.normalized(or: .forward)))
                let flap = sin(time * 9 + Float(i) * 1.3) * 0.75
                if m.wings.count == 2 {
                    m.wings[0].orientation = simd_quatf(angle: -flap, axis: SIMD3(0, 0, 1))
                    m.wings[1].orientation = simd_quatf(angle: flap, axis: SIMD3(0, 0, 1))
                }
            case .roller:
                let roll = (m.data.offset(at: courseTime).length * (cos(angle) >= 0 ? 1 : -1)) / max(m.data.r, 0.1)
                let axis = Vec3(0, 1, 0).cross(dir).normalized(or: .right)
                m.entity.orientation = simd_quatf(angle: roll, axis: axis)
            case .still, .spin, .swing, .pulse, .tumble:
                break
            }
        }
        // 石油王: ゆっくり左右にゆれて, ときどき小さくはねる(手をふって待っているように).
        for (i, c) in characters.enumerated() {
            let near = abs(c.data.p[2] - camera.z) < 900
            if c.entity.isEnabled != near { c.entity.isEnabled = near }
            guard near else { continue }
            let t = time + Float(i) * 1.7
            let hop = max(0, sin(t * 2.4)) * 0.05 * c.data.scale
            c.entity.position = vec(c.data.p) + Vec3(0, hop, 0)
            c.entity.orientation = simd_quatf(angle: c.data.yaw, axis: SIMD3(0, 1, 0))
                * simd_quatf(angle: sin(t * 1.2) * 0.07, axis: SIMD3(0, 0, 1))
        }
        for e in waterfallEntities {
            let near = abs(e.position.z - camera.z) < 600
            if e.isEnabled != near { e.isEnabled = near }
        }
        for e in vortexEntities {
            let near = abs(e.position.z - camera.z) < 600
            if e.isEnabled != near { e.isEnabled = near }
            if near { e.orientation = simd_quatf(angle: time * 2.6, axis: SIMD3(0, 1, 0)) }
        }
        updateSideWalls(plane: plane)
        for a in arrowSigns {
            let near = a.z < camera.z + 20 && a.z > camera.z - 700
            if a.entity.isEnabled != near { a.entity.isEnabled = near }
        }
        if let a = avalanche {
            if let z = chaserZ {
                if !a.isEnabled { a.isEnabled = true }
                // 雪崩はじゅうたんと同じ高さで迫る(地面だけを転がっているように見えないように).
                let p = world.pathPoint(z: z)
                a.position = Vec3(p.x, plane.y - 4, z + 8)
            } else if a.isEnabled {
                a.isEnabled = false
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
