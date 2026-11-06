import Foundation

/// コースの一覧(画面に出すための情報). 中身の重いデータは遊ぶときに読む.
struct CourseInfo: Identifiable, Equatable {
    let id: String
    let title: String
    let subtitle: String
    let length: Float
    let ringCount: Int
    let difficulty: Int
    /// アセットカタログの画像名(コースの静止画).
    var imageName: String { "Course_\(id)" }
}

enum CourseCatalog {
    /// アプリに入っているコースを, やさしい順に並べて返す.
    static func load(bundle: Bundle = .main) -> [CourseInfo] {
        AppConstants.courseOrder.compactMap { id in
            guard let url = bundle.url(forResource: id, withExtension: "json"),
                  let data = try? Data(contentsOf: url),
                  let course = try? CourseData.decode(from: data) else { return nil }
            return CourseInfo(id: id, title: course.title, subtitle: course.subtitle, length: course.length,
                              ringCount: course.rings.count, difficulty: AppConstants.courseDifficulty[id] ?? 1)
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
}
