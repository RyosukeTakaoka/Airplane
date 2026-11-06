// swift-tools-version:5.9
//
// ゲームの「頭脳」(PaperPlane/Core: 飛行物理・コースの当たり判定・リング・スコア・カメラ)
// だけを取り出してテストするためのパッケージ. 描画(RealityKit)や画面(SwiftUI)は
// 含まないので, Mac でも Linux でも `swift test` で確かめられる.
//
// アプリ本体は PaperPlane.xcodeproj で開く(同じ Core のファイルをそのまま使う).
import PackageDescription

let package = Package(
    name: "PaperPlaneCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "PaperPlaneCore", targets: ["PaperPlaneCore"]),
    ],
    targets: [
        .target(name: "PaperPlaneCore", path: "PaperPlane/Core"),
        .testTarget(name: "PaperPlaneCoreTests", dependencies: ["PaperPlaneCore"], path: "Tests/PaperPlaneCoreTests"),
    ]
)
