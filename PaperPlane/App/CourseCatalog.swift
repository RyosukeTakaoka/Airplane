import Foundation

/// ステージの一覧(画面に出すための情報). 中身の重いデータは遊ぶときに読む.
struct CourseInfo: Identifiable, Equatable {
    let id: String
    let title: String
    let subtitle: String
    /// 画面の右上に出す「いまいる場所」.
    var place: String? = nil
    let length: Float
    let ringCount: Int
    let gemCount: Int
    let difficulty: Int
    /// 区間の名前(3D のワールドは 3 つ, 映像のステージは 8 つ).
    let sectionTitles: [String]
    /// ソアリンの映像のステージか.
    let isVideo: Bool
    /// アセットカタログの画像名(ステージの静止画).
    var imageName: String { "Course_\(id)" }
}

enum CourseCatalog {
    /// アプリに入っているステージを, 旅の順番に並べて返す.
    static func load(bundle: Bundle = .main) -> [CourseInfo] {
        Campaign.stageIDs.compactMap { id in
            guard let url = bundle.url(forResource: id, withExtension: "json"),
                  let data = try? Data(contentsOf: url) else { return nil }
            let difficulty = AppConstants.courseDifficulty[id] ?? 2
            if id == Campaign.videoStageID {
                guard let v = try? VideoStageData.decode(from: data) else { return nil }
                return CourseInfo(id: id, title: v.title, subtitle: v.subtitle, length: 0,
                                  ringCount: v.targets.count, gemCount: 0, difficulty: difficulty,
                                  sectionTitles: v.sections.map(\.title), isVideo: true)
            }
            guard let course = try? CourseData.decode(from: data) else { return nil }
            return CourseInfo(id: id, title: course.title, subtitle: course.subtitle, place: course.place ?? course.title,
                              length: course.length,
                              ringCount: course.rings.count, gemCount: course.collectibles?.count ?? 0,
                              difficulty: difficulty, sectionTitles: course.sectionList.map(\.title), isVideo: false)
        }
    }

    /// 遊ぶために, コースの JSON と高さマップを読む.
    static func world(for id: String, bundle: Bundle = .main) throws -> CourseWorld {
        enum Missing: Error { case file(String) }
        func data(_ name: String, _ ext: String) throws -> Data {
            guard let url = bundle.url(forResource: name, withExtension: ext) else { throw Missing.file("\(name).\(ext)") }
            return try Data(contentsOf: url)
        }
        let course = try CourseData.decode(from: data(id, "json"))
        let ground = try Heightfield(data: data(course.heightfield, "height"))
        let far = try? Heightfield(data: data(course.farHeightfield, "height"))
        return CourseWorld(data: course, ground: ground, far: far)
    }

    static func videoStage(bundle: Bundle = .main) throws -> VideoStageData {
        enum Missing: Error { case file }
        guard let url = bundle.url(forResource: Campaign.videoStageID, withExtension: "json") else { throw Missing.file }
        return try VideoStageData.decode(from: Data(contentsOf: url))
    }
}
