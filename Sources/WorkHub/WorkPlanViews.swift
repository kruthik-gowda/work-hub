import SwiftUI
import WorkHubCore

private typealias WorkPlanState<Value> = SwiftUI.State<Value>

struct NativeWorkPlanEditor: View {
    @Binding var plan: WorkItemPlan
    let tasks: [DailyTask]
    let parentTaskID: UUID?
    @WorkPlanState private var newStep = ""
    @WorkPlanState private var query = ""
    private var matches: [DailyTask] {
        tasks.filter { $0.id != parentTaskID && !plan.dependsOn.contains($0.id) && $0.state != .dismissed && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Work steps", systemImage: "checklist").font(.headline); Spacer()
                Text("\(plan.completedSteps)/\(plan.steps.count)").font(.caption).foregroundStyle(.secondary)
                if !plan.steps.isEmpty { Button("Clear steps") { plan.steps = [] }.buttonStyle(.borderless) }
            }
            Text("Break down the work. Checking a step records local progress; the parent task and provider stay separate.").font(.caption).foregroundStyle(.secondary)
            ForEach(plan.steps) { step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Toggle("Complete step: "+step.title, isOn: Binding(get: { plan.steps.first { $0.id == step.id }?.completedAt != nil }, set: { completed in
                        if let index = plan.steps.firstIndex(where: { $0.id == step.id }) { plan.steps[index].completedAt = completed ? .now : nil }
                    })).labelsHidden().toggleStyle(.checkbox)
                    TextField("Step title", text: Binding(get: { plan.steps.first { $0.id == step.id }?.title ?? "" }, set: { title in
                        if let index = plan.steps.firstIndex(where: { $0.id == step.id }) { plan.steps[index].title = title }
                    })).textFieldStyle(.roundedBorder).accessibilityLabel("Step title")
                    Menu {
                        Button("Move up") { move(step.id, offset: -1) }.disabled(plan.steps.first?.id == step.id)
                        Button("Move down") { move(step.id, offset: 1) }.disabled(plan.steps.last?.id == step.id)
                        Divider()
                        Button("Remove step", role: .destructive) { plan.steps.removeAll { $0.id == step.id } }
                    } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).frame(width: 24).help("Reorder or remove this step")
                }
            }
            if plan.steps.isEmpty { Text("No steps yet.").font(.callout).foregroundStyle(.secondary) }
            HStack {
                TextField("Add a step", text: $newStep).textFieldStyle(.roundedBorder).onSubmit(addStep)
                Button("Add", action: addStep).disabled(newStep.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || newStep.count > 120 || plan.steps.count >= WorkItemPlan.maximumSteps)
            }
            Text("Up to 64 steps, 120 characters each. Changes are saved with Save context.").font(.caption2).foregroundStyle(.secondary)
            Divider().padding(.vertical, 4)
            Label("Dependencies", systemImage: "arrow.triangle.branch").font(.headline)
            Text("Choose local tasks that must finish first. Open, dismissed or unavailable tasks still block; reopening a dependency blocks again. Cycles are rejected.").font(.caption).foregroundStyle(.secondary)
            ForEach(plan.dependsOn, id: \.self) { id in
                let task = tasks.first { $0.id == id }
                HStack(alignment: .top) {
                    Image(systemName: task?.state == .completed ? "checkmark.circle" : "clock").foregroundStyle(task?.state == .completed ? .green : .secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(task?.title ?? "Unavailable saved task").lineLimit(2)
                        Text(task.map { $0.state == .completed ? "Complete locally" : $0.state == .dismissed ? "Dismissed · still blocking" : "Open · blocking" } ?? "Missing task · still blocking").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Remove") { plan.dependsOn.removeAll { $0 == id } }.buttonStyle(.borderless)
                }
            }
            DisclosureGroup("Choose a dependency (\(plan.dependsOn.count)/20)") {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Find a local task", text: $query).textFieldStyle(.roundedBorder)
                    ForEach(Array(matches.prefix(10))) { task in
                        Button { plan.dependsOn.append(task.id) } label: {
                            HStack { Text(task.title).lineLimit(2); Spacer(); Image(systemName: "plus.circle") }.frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain).disabled(plan.dependsOn.count >= WorkItemPlan.maximumDependencies)
                    }
                    Text(matches.isEmpty ? "No matching local tasks." : "Showing \(min(10, matches.count)) of \(matches.count) matching tasks. Search to narrow the list.").font(.caption).foregroundStyle(.secondary)
                }.padding(.top, 8)
            }
        }
    }
    private func addStep() {
        let title = newStep.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 120, title.rangeOfCharacter(from: .controlCharacters) == nil, plan.steps.count < WorkItemPlan.maximumSteps else { return }
        plan.steps.append(.init(title: title)); newStep = ""
    }
    private func move(_ id: UUID, offset: Int) {
        guard let index = plan.steps.firstIndex(where: { $0.id == id }), plan.steps.indices.contains(index+offset) else { return }
        plan.steps.swapAt(index, index+offset)
    }
}
