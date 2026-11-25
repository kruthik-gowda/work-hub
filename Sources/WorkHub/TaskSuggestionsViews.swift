import SwiftUI
import WorkHubCore

private typealias SuggestionViewState<Value> = SwiftUI.State<Value>

struct NativeTaskSuggestionsView: View {
    @ObservedObject var model: NativeWorkflowModel
    @SuggestionViewState private var showChoices = false
    @SuggestionViewState private var sourceFilter = "All sources"
    private var filtered: [TaskSuggestionEvidence] { model.taskSuggestions.filter { sourceFilter == "All sources" || $0.suggestion.sourceLabel == sourceFilter } }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Suggested next steps", systemImage: "sparkles").font(.title2).fontWeight(.semibold)
                Spacer()
                Button("Done") { model.suggestionsPresented = false }.keyboardShortcut(.cancelAction)
            }
            Text("Review the evidence, then choose what belongs in Today. Ranked locally using your follow-up dates, reply choices, focus and linked projects.").foregroundStyle(.secondary)
            HStack {
                Text("Slack task ideas require current Jira and personal-action checks.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Find personal Slack tasks…") { model.suggestionsPresented = false; model.findSlackTasks() }.disabled(model.isFixture)
            }
            HStack {
                Text("Loaded evidence and saved follow-ups · no automatic tasks or source writes").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Picker("Source", selection: $sourceFilter) {
                    Text("All sources").tag("All sources")
                    ForEach(Array(Set(model.suggestionInputs.map { $0.suggestion.sourceLabel })).sorted(), id: \.self) { Text($0).tag($0) }
                }.labelsHidden().frame(width: 155)
                Button("Refresh", action: model.refresh).disabled(model.isRefreshing)
            }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if filtered.isEmpty {
                        ContentUnavailableView("Nothing new to suggest", systemImage: "checkmark.circle", description: Text("Tracked, dismissed, waiting and stale items are excluded. Check source coverage if a connection has not loaded."))
                    }
                    ForEach(filtered, id: \.id) { item in suggestion(item) }
                    Toggle("Show deferred and dismissed suggestions", isOn: $showChoices).font(.caption)
                    if showChoices {
                        ForEach(model.suggestionInputs.filter { model.suggestionDecision($0).isHandled(version: $0.version) || model.suggestionDecision($0).isSnoozed(version: $0.version) }, id: \.id) { item in
                            HStack(alignment: .top) {
                                VStack(alignment: .leading) { Text(item.suggestion.title); Text(model.suggestionDecision(item).isHandled(version: item.version) ? "Dismissed for this version" : "Deferred for one hour").font(.caption).foregroundStyle(.secondary) }
                                Spacer(); Button("Restore") { model.restoreSuggestion(item) }
                            }.padding(12).background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }.padding(.trailing, 4)
            }
            HStack {
                Text(model.notice ?? "Your decisions are saved only on this Mac.").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                if model.undoTask != nil { Button("Undo capture", action: model.undoCapture) }
                if model.suggestionUndo != nil { Button("Undo decision", action: model.undoSuggestionChoice) }
                Button("View Today") { model.suggestionsPresented = false; model.page = .overview }
            }
        }.padding(24).frame(minWidth: 550, idealWidth: 650, maxWidth: 740, minHeight: 420, idealHeight: 610, maxHeight: 700)
    }
    private func suggestion(_ item: TaskSuggestionEvidence) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.suggestion.sourceLabel+" · "+item.suggestion.taskCategory.displayName).font(.caption).foregroundStyle(.secondary)
                    Text(item.suggestion.title).font(.headline).textSelection(.enabled)
                }
                Spacer(minLength: 12)
                if let label = item.suggestion.priority.displayLabel { Text(label).font(.caption).foregroundStyle(item.suggestion.priority >= .high ? Color.orange : Color.secondary) }
            }
            Text(item.explanation).font(.callout).textSelection(.enabled)
            if !item.suggestion.detail.isEmpty { Text(item.suggestion.detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
            if let date = item.suggestion.signalAt { Text(item.signal == .followUp ? "Follow-up date: "+date.formatted(date: .abbreviated, time: .omitted) : "Signal: "+date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary) }
            DisclosureGroup("Evidence and coverage") {
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.coverage).font(.caption).foregroundStyle(.secondary)
                    Text("These are local rules over loaded metadata. Message bodies, unseen history, ownership and deadlines are not inferred.").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 5)
            }.font(.caption)
            HStack {
                Button("Add to Today") { model.acceptSuggestion(item) }.buttonStyle(.borderedProminent)
                if item.suggestion.evidenceURL != nil { Button("Open source") { model.openSuggestion(item) } }
                Spacer()
                Button("Later") { model.decideSuggestion(item, later: true) }.help("Hide this version for one hour")
                Button("Dismiss") { model.decideSuggestion(item, later: false) }.help("Hide this version; new source activity can reappear")
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(.background, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(nsColor: .separatorColor).opacity(0.5)))
    }
}
