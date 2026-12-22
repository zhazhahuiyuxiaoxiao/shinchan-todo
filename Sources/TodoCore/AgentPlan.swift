import Foundation

public enum AgentPlanError: LocalizedError {
    case invalid, duplicate, changed, incomplete
    public var errorDescription: String? {
        switch self {
        case .invalid: "学习计划内容有误，请检查日期、任务编号和语雀地址。"
        case .duplicate: "发现重复的学习编号。请先在清单里核对，未覆盖已有任务。"
        case .changed: "清单或编辑状态已改变，请刷新再导入。"
        case .incomplete: "未能确认所有学习项。请刷新核对后再补齐。"
        }
    }
}

public struct AgentLesson: Decodable, Identifiable, Sendable {
    public let id: String
    public let day: String
    public let minutes: Int
    public let title: String
    public let detail: String
    public let url: URL
    public let chapter: String
    public let python: Bool
    public var course: String { python ? "AI-Python" : "AI速通" }
    public var stageID: UUID { AgentPlan.stageID(python) }
    var marker: String { "【Agent学习 \(id)】" }
    var date: Date? {
        var parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let year = parts.removeFirst()
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: DateComponents(year: year, month: parts[0], day: parts[1])),
              FocusNotes.dayString(date) == day else { return nil }
        return date
    }

    func draft(route: LearningRoute, today: Date) throws -> TaskDraft {
        guard let stage = route.stages.first(where: { $0.id == stageID }), let date else { throw AgentPlanError.invalid }
        let context = LearningContext(routeID: route.id, stageID: stageID)
        let info = LearningRouteSummary(context: context, routeTitle: route.title, stageTitle: stage.title,
            completedStages: route.completedCount, totalStages: route.stages.count, stageCompleted: stage.completedAt != nil)
        let daily = FocusDailySummary(day: FocusNotes.dayString(today), goalMinutes: minutes, todayMinutes: 0, route: info)
        let summary = FocusSummary(minutes: min(25, minutes), rounds: 0, totalMinutes: 0, lastCompleted: nil, occurrence: "单次", daily: daily)
        var result = TaskDraft()
        result.title = "[Agent] \(chapter.components(separatedBy: " · ")[0]) · \(title)"
        result.dueDate = date
        result.notes = try FocusNotes.replacing(in: "\(course) · \(chapter) · \(minutes) 分钟\n\(detail)\n\(url.absoluteString)\n\(marker)", summary: summary)
        return result
    }
}

public struct AgentEntry: Identifiable, Sendable {
    public let lesson: AgentLesson
    public let task: TodoTask?
    public var id: String { lesson.id }
    public var done: Bool { task?.completed == true }
    public var date: Date? { if let task { return task.dueDate }; return lesson.date }
    public func today(on now: Date) -> Bool { date.map { Calendar.current.isDate($0, inSameDayAs: now) } ?? false }
    public func overdue(on now: Date) -> Bool {
        !done && task != nil && (date.map { $0 < Calendar.current.startOfDay(for: now) } ?? false)
    }
}

public struct AgentPlan: Sendable {
    public static let routeID = UUID(uuidString: "497F73C7-A821-4881-B97B-811C75538DE5")!
    public static func stageID(_ python: Bool) -> UUID {
        UUID(uuidString: python ? "8BA87D33-BC13-48E0-94B1-1D05F94BAFCB" : "0B722D47-C0EF-4617-B6B4-B96AD2BB1DC2")!
    }
    public let lessons: [AgentLesson]
    private let markers: Set<String>
    public init(data: Data) throws {
        let rows = try JSONDecoder().decode([AgentLesson].self, from: data)
        guard !rows.isEmpty, Set(rows.map(\.id)).count == rows.count, rows.allSatisfy({
            !$0.id.isEmpty && $0.id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } &&
            !$0.title.isEmpty && !$0.chapter.isEmpty && $0.date != nil && (1...240).contains($0.minutes) &&
            $0.url.scheme == "https" && $0.url.host == "www.yuque.com" && $0.url.user == nil &&
            $0.url.password == nil && $0.url.query == nil && $0.url.port == nil && $0.url.pathComponents.count > 2
        }) else { throw AgentPlanError.invalid }
        lessons = rows
        markers = Set(rows.map(\.marker))
    }
    private func matching(_ task: TodoTask) -> [String] {
        guard task.notes.contains("【Agent学习 ") else { return [] }
        return task.notes.split(whereSeparator: \.isNewline).compactMap { line in
            line.hasPrefix("【Agent学习 ") && markers.contains(String(line)) ? String(line) : nil
        }
    }
    public func contains(_ task: TodoTask) -> Bool { !matching(task).isEmpty }
    public func entries(tasks: [TodoTask]) -> [AgentEntry] {
        var index = [String:TodoTask]()
        for task in tasks {
            let keys = matching(task)
            if keys.count == 1 { index[keys[0]] = task }
        }
        return lessons.map { AgentEntry(lesson: $0, task: index[$0.marker]) }
    }
    func missing(in tasks: [TodoTask]) throws -> [AgentLesson] {
        var seen = Set<String>()
        for task in tasks {
            let keys = matching(task)
            guard keys.count <= 1 else { throw AgentPlanError.duplicate }
            if let key = keys.first, !seen.insert(key).inserted { throw AgentPlanError.duplicate }
        }
        return lessons.filter { !seen.contains($0.marker) }
    }
}

@MainActor extension FocusController {
    func ensureAgentRoute() throws -> LearningRoute {
        guard !storageBlocked, !hasUnsavedArchive else { throw LearningError.saveFailed }
        let routeID = AgentPlan.routeID
        if !archive.routes.contains(where: { $0.id == routeID }) {
            try addRoute(title: "Agent 学习", id: routeID)
        }
        for python in [false, true] {
            let stageID = AgentPlan.stageID(python)
            if !archive.routes.contains(where: { $0.id == routeID && $0.stages.contains { $0.id == stageID } }) {
                try addStage(title: python ? "AI-Python" : "AI速通", to: routeID, id: stageID)
            }
        }
        guard let route = archive.routes.first(where: { $0.id == routeID }) else { throw LearningError.missingStage }
        return route
    }
}
