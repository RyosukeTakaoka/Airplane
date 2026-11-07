import RealityKit
import UIKit

extension MeshData {
    /// RealityKit のメッシュにする.
    func meshResource(name: String) throws -> MeshResource {
        var d = MeshDescriptor(name: name)
        d.positions = MeshBuffers.Positions(positions)
        d.normals = MeshBuffers.Normals(normals)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
        d.primitives = .triangles(indices)
        return try MeshResource.generate(from: [d])
    }
}

extension UIColor {
    /// コースの JSON にある sRGB の色 [r, g, b].
    convenience init(srgb c: [Float], alpha: CGFloat = 1) {
        self.init(red: CGFloat(c.count > 0 ? c[0] : 1), green: CGFloat(c.count > 1 ? c[1] : 1),
                  blue: CGFloat(c.count > 2 ? c[2] : 1), alpha: alpha)
    }
}

/// 材質(マテリアル)の作り方を 1 か所にまとめる. 見た目の調整はここで行う.
@MainActor
enum Materials {
    /// 地面: 上から見た色の画像. 紙のような, つやの無い面.
    static func ground(_ texture: TextureResource) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: .white, texture: .init(texture))
        m.roughness = .init(floatLiteral: 0.95)
        m.metallic = .init(floatLiteral: 0)
        m.specular = .init(floatLiteral: 0.25)
        // 自分で組み立てたメッシュなので, 表裏の向きの約束が違っても消えないよう両面を描く.
        m.faceCulling = .none
        return m
    }

    /// 崖: 横から貼るくり返しの岩の模様.
    static func rock(_ texture: TextureResource) -> PhysicallyBasedMaterial {
        var m = ground(texture)
        m.roughness = .init(floatLiteral: 0.88)
        m.specular = .init(floatLiteral: 0.35)
        return m
    }

    /// 水面: 空が映るようにつやを出し, 少し透かして川底の色を見せる.
    /// さざ波の法線画像を毎コマずらすと流れて見える(`waterOffset`).
    static func water(color: [Float], normal: TextureResource?, offset: SIMD2<Float> = .zero) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(srgb: color))
        m.roughness = .init(floatLiteral: 0.07)
        m.metallic = .init(floatLiteral: 0.0)
        m.specular = .init(floatLiteral: 1.0)
        m.clearcoat = .init(floatLiteral: 0.6)
        m.clearcoatRoughness = .init(floatLiteral: 0.05)
        if let normal { m.normal = .init(texture: .init(normal)) }
        m.textureCoordinateTransform = .init(offset: offset, scale: SIMD2(1, 1), rotation: 0)
        m.blending = .transparent(opacity: .init(floatLiteral: 0.84))
        m.faceCulling = .none
        return m
    }

    /// 小物(木・岩・雲の塔): 色見本の画像を共有する.
    static func props(_ atlas: TextureResource, glow: Bool) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: .white, texture: .init(atlas))
        m.roughness = .init(floatLiteral: 0.9)
        m.specular = .init(floatLiteral: 0.2)
        if glow {
            // 雲は光が中まで届くので, 影の側も明るい. 少し自分で光らせて近づける.
            m.emissiveColor = .init(color: UIColor(red: 0.55, green: 0.62, blue: 0.80, alpha: 1))
            m.emissiveIntensity = 0.35
        }
        return m
    }

    /// 空のドーム: 光の影響を受けない(画像の色がそのまま見える).
    static func sky(_ texture: TextureResource) -> UnlitMaterial {
        var m = UnlitMaterial()
        m.color = .init(tint: .white, texture: .init(texture))
        return m
    }

    /// 雲のビルボード. 遠いほど薄くする(霧の代わり).
    static func cloud(_ texture: TextureResource, tint: UIColor, opacity: Float) -> UnlitMaterial {
        var m = UnlitMaterial()
        m.color = .init(tint: tint, texture: .init(texture))
        m.blending = .transparent(opacity: .init(floatLiteral: opacity))
        return m
    }

    /// リング: 金属のつや + ほんのり光る. ブーストのリングは水色.
    static func ring(boost: Bool, glow: Float) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        let base = boost ? UIColor(red: 0.35, green: 0.80, blue: 1.0, alpha: 1) : UIColor(red: 1.0, green: 0.74, blue: 0.24, alpha: 1)
        let emissive = boost ? UIColor(red: 0.25, green: 0.70, blue: 1.0, alpha: 1) : UIColor(red: 1.0, green: 0.55, blue: 0.12, alpha: 1)
        m.baseColor = .init(tint: base)
        m.metallic = .init(floatLiteral: 1.0)
        m.roughness = .init(floatLiteral: 0.28)
        m.emissiveColor = .init(color: emissive)
        m.emissiveIntensity = glow
        return m
    }

    /// ゴールの大きな輪: 白と金.
    static func finish(glow: Float) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: 1.0, green: 0.96, blue: 0.86, alpha: 1))
        m.metallic = .init(floatLiteral: 0.6)
        m.roughness = .init(floatLiteral: 0.3)
        m.emissiveColor = .init(color: UIColor(red: 1.0, green: 0.85, blue: 0.45, alpha: 1))
        m.emissiveIntensity = glow
        return m
    }

    /// じゅうたん: 毛足のある布. つやは無く, 裏も見える.
    static func carpet(_ texture: TextureResource) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: .white, texture: .init(texture))
        m.roughness = .init(floatLiteral: 0.92)
        m.specular = .init(floatLiteral: 0.3)
        m.sheen = .init(tint: UIColor(white: 0.35, alpha: 1))
        m.faceCulling = .none
        return m
    }

    /// 虹色の輪(はるの川). 輪にそって色が変わる画像を貼り, ほんのり光る.
    static func rainbowRing(_ texture: TextureResource, glow: Float) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: .white, texture: .init(texture))
        m.metallic = .init(floatLiteral: 0.3)
        m.roughness = .init(floatLiteral: 0.35)
        m.emissiveColor = .init(color: .white, texture: .init(texture))
        m.emissiveIntensity = glow * 0.8
        return m
    }

    /// 六角形・ひし形のゲート: 白く光る枠(参考画像の, 光の枠のような). 次にねらうものは明るく.
    static func lightGate(highlight: Bool) -> UnlitMaterial {
        var m = UnlitMaterial()
        m.color = .init(tint: highlight ? UIColor(red: 1.0, green: 0.98, blue: 0.82, alpha: 1)
                                        : UIColor(red: 0.92, green: 0.90, blue: 0.84, alpha: 1))
        return m
    }

    /// チェックポイントのゲート(緑の光)と, ワープの輪(紫の光).
    static func checkpointGate(glow: Float, warp: Bool) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        let c = warp ? UIColor(red: 0.85, green: 0.62, blue: 1.0, alpha: 1) : UIColor(red: 0.40, green: 1.0, blue: 0.80, alpha: 1)
        m.baseColor = .init(tint: c)
        m.metallic = .init(floatLiteral: 0.4)
        m.roughness = .init(floatLiteral: 0.3)
        m.emissiveColor = .init(color: c)
        m.emissiveIntensity = glow
        return m
    }

    /// 宝石: すきとおった色で, 自分でも光る.
    static func gem(color: UIColor) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: color)
        m.metallic = .init(floatLiteral: 0.2)
        m.roughness = .init(floatLiteral: 0.08)
        m.specular = .init(floatLiteral: 1.0)
        m.clearcoat = .init(floatLiteral: 1.0)
        m.emissiveColor = .init(color: color)
        m.emissiveIntensity = 0.9
        return m
    }

    /// 灯り(紙の袋の中で火がともる). 光を受けず, そのまま明るい.
    static func lantern() -> UnlitMaterial {
        var m = UnlitMaterial()
        m.color = .init(tint: UIColor(red: 1.0, green: 0.72, blue: 0.36, alpha: 1))
        return m
    }

    /// 光る小物(地面の灯籠など): 色見本の画像をそのまま明るく.
    static func propsGlow(_ atlas: TextureResource) -> UnlitMaterial {
        var m = UnlitMaterial()
        m.color = .init(tint: .white, texture: .init(atlas))
        return m
    }

    /// 光を受けない, 半透明の板(風の筋・飛行機雲・影).
    static func overlay(_ texture: TextureResource?, color: UIColor, opacity: Float) -> UnlitMaterial {
        var m = UnlitMaterial()
        if let texture {
            m.color = .init(tint: color, texture: .init(texture))
        } else {
            m.color = .init(tint: color)
        }
        m.blending = .transparent(opacity: .init(floatLiteral: opacity))
        return m
    }
}
