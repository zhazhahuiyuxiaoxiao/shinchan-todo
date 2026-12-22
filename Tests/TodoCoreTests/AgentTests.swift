import Foundation
import TodoCore
import TodoSystem

@MainActor func checkAgentPlan() async throws {
    let data = Data(#"""
    [{"id":"test-01","day":"2026-12-17","minutes":15,"title":"阅读","detail":"第一节","chapter":"示例","url":"https://www.yuque.com/example/one","python":false},
     {"id":"test-02","day":"2026-12-18","minutes":90,"title":"练习","detail":"第二节","chapter":"示例二","url":"https://www.yuque.com/example/two","python":true}]
    """#.utf8)
    let plan = try AgentPlan(data: data)
    let backend = MemoryBoundary()
    let original = TodoTask(id: "old", calendarID: "bound", title: "[Agent] 阅读", notes: "原始备注")
    backend.records["old"] = original
    let model = TodoController(backend: backend, calendarID: "bound")
    let focus = FocusController(todo: model, store: MemoryFocusStore(), notifier: DemoFocusNotifier())
    await model.refresh()
    try await model.importAgent(plan, focus: focus)
    try await model.importAgent(plan, focus: focus)
    expect(model.tasks.count == 3 && model.statistics.pending == 3)
    expect(backend.records["old"] == original && focus.archive.routes.count == 1)
    let entries = plan.entries(tasks: model.tasks)
    guard let first = entries.first?.task, let last = entries.last?.task, let date = last.dueDate else {
        expect(false); return
    }
    expect(focus.dailyGoal(for: first) == 15 && focus.learningContext(for: first)?.routeID == AgentPlan.routeID)
    expect(entries.filter { $0.overdue(on: date) }.count == 1)
    expect(entries.filter { $0.today(on: date) }.count == 1)
    await model.toggle(first)
    let after = plan.entries(tasks: model.tasks)
    expect(after.filter(\.done).count == 1 && after.filter { $0.overdue(on: date) }.isEmpty)
    expect(focus.archive.routes[0].completedCount == 0)
    expect(after.last?.task?.dueDate == date)
    if let changed = after.first?.task { await model.toggle(changed) }
    expect(!plan.entries(tasks: model.tasks)[0].done)
    if let restored = plan.entries(tasks: model.tasks)[0].task {
        _ = model.select(restored)
        model.draft.dueDate = date
        await model.save()
        expect(plan.entries(tasks: model.tasks).filter { $0.today(on: date) }.count == 2)
    }
    backend.records.removeValue(forKey: last.id)
    backend.failWrites = true
    await expectThrowsAsync(.readOnly) { try await model.importAgent(plan, focus: focus) }
    backend.failWrites = false
    try await model.importAgent(plan, focus: focus)
    expect(backend.records.count == 3 && backend.records[first.id]?.dueDate == date)
    backend.access = .denied
    await expectThrowsAsync(.permission) { try await model.importAgent(plan, focus: focus) }
    expect(backend.records["old"] == original)
    let bad = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "www.yuque.com", with: "example.org")
    expect((try? AgentPlan(data: Data(bad.utf8))) == nil)
    let duplicate = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "test-02", with: "test-01")
    expect((try? AgentPlan(data: Data(duplicate.utf8))) == nil)
}
