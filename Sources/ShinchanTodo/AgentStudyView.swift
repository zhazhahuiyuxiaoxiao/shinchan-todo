import SwiftUI
import TodoCore

// Only the user's local build carries the private timetable. Public builds omit this section.
enum AgentCatalog {
    static let file = Bundle.main.url(forResource: "AgentStudy", withExtension: "json")
    static var available: Bool { file != nil }
    static let plan: AgentPlan? = file.flatMap { try? AgentPlan(data: Data(contentsOf: $0)) }
}

struct AgentStudyView: View {
    @ObservedObject var model: TodoController
    @ObservedObject var focus: FocusController
    let demo: Bool
    let edit: (TodoTask) -> Void
    @State private var importing = false
    @State private var failure: String?
    @State private var expanded = Set<String>()
    @State private var openCourses = Set<Bool>()
    @State private var replace: TodoTask?
    @State private var showBacklog = true

    var body: some View {
        if let plan = AgentCatalog.plan {
            dashboard(plan)
        } else {
            Text("学习计划无法读取，请核对安装包。").padding()
        }
    }

    private func dashboard(_ plan: AgentPlan) -> some View {
        let rows = plan.entries(tasks: model.tasks)
        let today = rows.filter { $0.today(on: model.now) }
        let late = rows.filter { $0.overdue(on: model.now) }
        let missing = rows.filter { $0.task == nil }.count
        let needsRoute = !focus.archive.routes.contains { $0.id == AgentPlan.routeID }
        let keys = Set(rows.compactMap { $0.task.map(FocusKey.init(task:)) })
        let records = focus.archive.records.filter { keys.contains($0.key) }
        let stats = FocusStatistics(records: records, now: model.now)
        let next = rows.first { !$0.done }
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    overview(rows, records: records)
                    if let failure {
                        Label(failure, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Crayon.red).textSelection(.enabled)
                    }
                    if missing > 0 || needsRoute {
                        HStack {
                            Text(missing == rows.count ? "先看计划，再加入待办。" : "还有 \(missing) 项未关联。")
                            Spacer()
                            Button(missing == rows.count ? "加入学习计划" : "补齐关联") { importing = true }
                                .buttonStyle(CrayonButton()).disabled(model.busy || model.loading || focus.storageBlocked)
                        }.paperPanel()
                    }
                    if !late.isEmpty {
                        DisclosureGroup("待补学 · \(late.count) 项", isExpanded: $showBacklog) {
                            taskRows(late, records: records)
                        }.font(.headline).paperPanel()
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Text("今天学什么？").font(.system(size: 19, weight: .black, design: .rounded))
                            Text(model.now, format: .dateTime.month().day().weekday()).foregroundStyle(Crayon.muted)
                            Spacer()
                            Text("完成 \(today.filter(\.done).count)/\(today.count)　专注 \(stats.todayMinutes)/\(today.reduce(0) { $0 + $1.lesson.minutes }) 分钟")
                                .font(.callout.bold()).monospacedDigit()
                        }
                        if today.isEmpty {
                            Text(late.isEmpty ? "今天没有排课，可以休息。" : "今天没有新课，可以补学。")
                        } else {
                            taskRows(today, records: records)
                            if today.allSatisfy(\.done) { Text("今天学完啦！").font(.headline).foregroundStyle(Crayon.red) }
                        }
                    }.paperPanel()
                    HStack {
                        Text("我的课程").font(.system(size: 19, weight: .black, design: .rounded))
                        Text("本周专注 \(stats.weekMinutes) 分钟").font(.callout).foregroundStyle(Crayon.muted)
                        Spacer()
                        if let next {
                            Button("继续学习 →") {
                                openCourses.insert(next.lesson.python)
                                expanded.insert(next.lesson.chapter)
                                DispatchQueue.main.async { proxy.scrollTo(next.id, anchor: .center) }
                            }.buttonStyle(StudyLinkStyle())
                        }
                    }
                    ForEach([false, true], id: \.self) { python in
                        course(rows.filter { $0.lesson.python == python }, python: python, records: records)
                    }
                }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
            }.background(LinearGradient(colors: [Crayon.cream, Crayon.yellow.opacity(0.14)], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .onAppear {
            if let next {
                openCourses.insert(next.lesson.python)
                expanded.insert(next.lesson.chapter)
            }
        }
        .alert("加入这份学习计划？", isPresented: $importing) {
            Button("取消", role: .cancel) {}
            Button("确认加入") {
                failure = nil
                Task {
                    do { try await model.importAgent(plan, focus: focus) }
                    catch { failure = "导入未完成。\(error.localizedDescription) 请先刷新核对。" }
                }
            }
        } message: {
            Text(demo ? "仅在内存演示，退出后清空。" : "将向已绑定的苹果提醒事项清单补入 \(missing) 项。原任务保留，完成比例会更新。任务和语雀链接可能同步至其他设备。")
        }
        .alert("放弃当前计时？", isPresented: Binding(get: { replace != nil }, set: { if !$0 { replace = nil } }), presenting: replace) { task in
            Button("保留计时", role: .cancel) {}
            Button("放弃并开始", role: .destructive) { Task { await focus.start(task, replace: true) } }
        } message: { _ in Text("未完成的这一轮不计入专注时间。") }
    }

    private func overview(_ rows: [AgentEntry], records: [FocusRecord]) -> some View {
        let count = rows.filter(\.done).count
        let ratio = Double(count) / Double(rows.count)
        let days = Dictionary(grouping: rows, by: { $0.lesson.day })
        let doneDays = days.values.filter { $0.allSatisfy(\.done) }.count
        let minutes = records.reduce(0) { $0 + $1.minutes }
        let goal = rows.reduce(0) { $0 + $1.lesson.minutes }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Agent 学习").font(.system(size: 25, weight: .black, design: .rounded))
                Text("Python 路线").font(.caption.bold()).padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Crayon.sky, in: Capsule())
                Spacer()
                Text(ratio, format: .percent.precision(.fractionLength(0))).font(.title.bold())
            }
            ProgressView(value: ratio).tint(Crayon.red)
            HStack {
                Text("已完成 \(count) / \(rows.count) 项")
                Spacer()
                Text("学完 \(doneDays) / \(days.count) 天")
                Spacer()
                Text("专注 \(minutes / 60) 时 \(minutes % 60) 分 / \(goal / 60) 小时")
                Spacer()
                if let last = rows.last { Text("目标 " + last.lesson.day) }
            }.font(.callout.weight(.medium)).monospacedDigit()
        }
    }

    private func course(_ rows: [AgentEntry], python: Bool, records: [FocusRecord]) -> some View {
        let chapters = rows.reduce(into: [String]()) { list, row in
            if !list.contains(row.lesson.chapter) { list.append(row.lesson.chapter) }
        }
        let stage = focus.archive.routes.first { $0.id == AgentPlan.routeID }?.stages.first { $0.id == AgentPlan.stageID(python) }
        return DisclosureGroup(isExpanded: isOpen(python, in: $openCourses)) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(chapters, id: \.self) { chapter in
                    let items = rows.filter { $0.lesson.chapter == chapter }
                    Divider()
                    DisclosureGroup(isExpanded: isOpen(chapter, in: $expanded)) {
                        taskRows(items, records: records)
                    } label: {
                        HStack {
                            Text(chapter).font(.body.bold())
                            Spacer()
                            Text("\(items.filter(\.done).count) / \(items.count)").monospacedDigit()
                        }
                    }
                }
            }.padding(.top, 8)
        } label: {
            HStack {
                Text(python ? "AI-Python" : "AI速通").font(.title3.bold())
                Text("\(rows.filter(\.done).count) / \(rows.count) 项").foregroundStyle(Crayon.muted)
                Spacer()
                if let stage {
                    Button(stage.completedAt == nil ? "阶段打卡" : "撤销打卡") {
                        do { try focus.toggleStage(stage.id, in: AgentPlan.routeID); failure = nil }
                        catch { failure = error.localizedDescription }
                    }.disabled(model.busy || focus.storageBlocked)
                }
            }
        }.paperPanel()
    }

    private func isOpen<T: Hashable>(_ value: T, in set: Binding<Set<T>>) -> Binding<Bool> {
        Binding(get: { set.wrappedValue.contains(value) }, set: { selected in
            if selected { set.wrappedValue.insert(value) } else { set.wrappedValue.remove(value) }
        })
    }

    private func taskRows(_ rows: [AgentEntry], records: [FocusRecord]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                Divider()
                HStack(spacing: 12) {
                    if let task = row.task {
                        Button { Task { await model.toggle(task) } } label: {
                            Image(systemName: row.done ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 23)).foregroundStyle(row.done ? Crayon.red : Crayon.ink)
                                .frame(width: 32, height: 36).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(model.busy)
                            .accessibilityLabel((row.done ? "恢复 " : "完成 ") + row.lesson.title)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(row.lesson.title).font(.system(size: 15, weight: .semibold)).strikethrough(row.done)
                            .fixedSize(horizontal: false, vertical: true).help(row.lesson.detail)
                        HStack(spacing: 7) {
                            if let due = row.date { Text(due, format: .dateTime.month().day()) }
                            Text(row.lesson.chapter)
                            Text("预计 \(row.lesson.minutes) 分")
                            if let task = row.task {
                                let minutes = records.filter { $0.key == FocusKey(task: task) }.reduce(0) { $0 + $1.minutes }
                                if minutes > 0 { Text("已学 \(minutes) 分") }
                            }
                        }.font(.caption).foregroundStyle(Crayon.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Link("打开语雀", destination: row.lesson.url)
                        .buttonStyle(StudyLinkStyle())
                        .help(row.lesson.detail)
                    if let task = row.task {
                        let active = focus.archive.run?.key == FocusKey(task: task) && (focus.archive.run?.remaining ?? 0) > 0
                        Button(active ? "计时中" : "专注") {
                            if focus.needsReplacement(for: task) { replace = task }
                            else { Task { await focus.start(task) } }
                        }.buttonStyle(CrayonButton(fill: Crayon.yellow)).fixedSize()
                            .disabled(active || task.completed || model.busy || focus.storageBlocked)
                        Button { edit(task) } label: { Image(systemName: "pencil").frame(width: 24, height: 30) }
                            .buttonStyle(.plain).accessibilityLabel("编辑 " + row.lesson.title)
                            .help("调整日期或查看任务").disabled(model.busy)
                    }
                }.padding(.vertical, 10).id(row.id)
            }
        }
    }
}

private struct StudyLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        LinkFace(configuration: configuration)
    }

    private struct LinkFace: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovering = false

        var body: some View {
            let pressed = configuration.isPressed
            let raised = hovering && !pressed
            let shape = RoundedRectangle(cornerRadius: 10)
            let fill = hovering ? Crayon.sky : Crayon.sky.opacity(0.32)
            return configuration.label
                .font(.callout.bold()).fixedSize()
                .foregroundStyle(pressed ? Crayon.paper : Crayon.ink)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background {
                    shape.fill(pressed ? Crayon.ink : fill)
                        .shadow(color: raised ? Crayon.ink : .clear, radius: 0, x: 2, y: 2)
                }
                .overlay(shape.strokeBorder(Crayon.ink.opacity(hovering ? 1 : 0.45),
                                            lineWidth: hovering ? 1.5 : 1))
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
        }
    }
}
