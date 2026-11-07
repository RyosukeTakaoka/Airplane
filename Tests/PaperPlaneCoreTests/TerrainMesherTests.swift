import XCTest
@testable import PaperPlaneCore

final class TerrainMesherTests: XCTestCase {
    func faceNormals(_ m: MeshData) -> [Vec3] {
        stride(from: 0, to: m.indices.count, by: 3).map { i in
            let a = m.positions[Int(m.indices[i])], b = m.positions[Int(m.indices[i + 1])], c = m.positions[Int(m.indices[i + 2])]
            return (b - a).cross(c - a).normalized(or: .zero)
        }
    }

    func testChunkMeshIsValidAndFacesUp() throws {
        let world = try loadWorld("countryside")
        let chunk = world.data.chunks[6]          // 川の谷(はじめの区画はキャンパスの台地)
        let m = TerrainMesher.chunk(world.ground, zMax: chunk.zMax, zMin: chunk.zMin, splitRock: true, uv: .init())
        XCTAssertEqual(m.ground.positions.count, 201 * 81)
        XCTAssertFalse(m.rock.isEmpty, "the river canyon has cliffs")
        XCTAssertEqual(m.ground.triangleCount + m.rock.triangleCount, 200 * 80 * 2)
        for mesh in [m.ground, m.rock] {
            XCTAssertTrue(mesh.indices.allSatisfy { Int($0) < mesh.positions.count })
            XCTAssertEqual(mesh.normals.count, mesh.positions.count)
            XCTAssertEqual(mesh.uvs.count, mesh.positions.count)
            // すべての面が上(空)を向いている = 上から見える.
            XCTAssertTrue(faceNormals(mesh).allSatisfy { $0.y > 0 })
        }
        // 地面の面は崖の面よりゆるい.
        XCTAssertTrue(faceNormals(m.ground).allSatisfy { $0.y >= TerrainMesher.rockSlopeNY - 1e-4 })
        // 区画の端と端がつながっている(次の区画の最初の行 = この区画の最後の行).
        let next = TerrainMesher.chunk(world.ground, zMax: world.data.chunks[7].zMax, zMin: world.data.chunks[7].zMin,
                                       splitRock: false, uv: .init())
        XCTAssertEqual(m.ground.positions.last, next.ground.positions[200])
    }

    func testUVsCoverChunk() throws {
        let world = try loadWorld("countryside")
        let chunk = world.data.chunks[0]
        let m = TerrainMesher.chunk(world.ground, zMax: chunk.zMax, zMin: chunk.zMin, splitRock: false, uv: .init())
        // 最初の頂点は (x 最小, z 最大) = 画像の左上 = UV (0, 1)(下から数える約束のとき).
        XCTAssertEqual(m.ground.uvs.first!.x, 0, accuracy: 1e-4)
        XCTAssertEqual(m.ground.uvs.first!.y, 1, accuracy: 1e-4)
        let flipped = TerrainMesher.chunk(world.ground, zMax: chunk.zMax, zMin: chunk.zMin, splitRock: false,
                                          uv: .init(originAtBottom: false))
        XCTAssertEqual(flipped.ground.uvs.first!.y, 0, accuracy: 1e-4)
    }

    func testWaterAndFar() throws {
        let world = try loadWorld("countryside")
        let water = TerrainMesher.riverWater(world, zMax: 40, zMin: -216)
        XCTAssertTrue(faceNormals(water).allSatisfy { $0.y > 0.99 })
        let far = TerrainMesher.far(world.far!, innerHalfWidth: 320, innerZ: -2520...40, uv: .init())
        XCTAssertTrue(faceNormals(far).allSatisfy { $0.y > 0 })
        XCTAssertEqual(TerrainMesher.flatWater(halfWidth: 10, zMax: 0, zMin: -10).triangleCount, 2)
    }

    func testPropMerge() {
        var cube = MeshData()
        cube.positions = [Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1)]
        cube.normals = [Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1)]
        cube.uvs = Array(repeating: SIMD2(0, 0), count: 3)
        cube.indices = [0, 1, 2]
        var m = MeshData()
        m.append(cube, translation: Vec3(10, 0, 0), yaw: .pi / 2, scale: Vec3(2, 2, 2))
        m.append(cube, translation: .zero, yaw: 0, scale: Vec3(1, 1, 1))
        XCTAssertEqual(m.indices, [0, 1, 2, 3, 4, 5])
        // (1,0,0) を 2 倍 → 90° 回す → z = -2, x 移動 10.
        XCTAssertEqual(m.positions[0].x, 10, accuracy: 1e-4)
        XCTAssertEqual(m.positions[0].z, -2, accuracy: 1e-4)
        XCTAssertEqual(m.normals[0].length, 1, accuracy: 1e-4)
    }
}
