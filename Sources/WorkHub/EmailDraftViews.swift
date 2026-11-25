import AppKit
import SwiftUI
import WorkHubCore

private typealias DraftViewState<Value> = SwiftUI.State<Value>

struct NativeEmailDraftEditor: View {
    @ObservedObject var model: NativeWorkflowModel
    let session: EmailDraftEditorSession
    @DraftViewState private var text = ""
    @DraftViewState private var deleting = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Unsent email draft", systemImage: "square.and.pencil").font(.title2).fontWeight(.semibold)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(session.subject).font(.headline).textSelection(.enabled)
                    Text("From "+session.sender).textSelection(.enabled)
                    if let checked = session.checkedAt { Text("Source metadata checked "+checked.formatted()+". This is saved context, not a current mail read.").font(.caption).foregroundStyle(.secondary) }
                    if let previous = session.existing, let source = session.source, previous.messageID != source.messageID {
                        Label("This save replaces the conversation’s saved draft and attaches it to the selected message. Compare both messages before saving.", systemImage: "exclamationmark.triangle").font(.callout)
                    }
                    if let url = session.sourceURL {
                        Text(url.absoluteString).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        Button("Open original email") { model.open(url) }
                    }
                    Text("For AI wording, select email text in Assistant, review its local-model prompt and copy the suggestion here. Saving does not start a model.").font(.caption).foregroundStyle(.secondary)
                    Text("Draft text to save on this Mac").font(.headline)
                    TextEditor(text: $text).font(.body).frame(minHeight: 180).padding(5).background(.background, in: RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                    Text("\(text.utf8.count) / 16,000 bytes · nothing is sent or saved to Gmail").font(.caption).foregroundStyle(.secondary)
                    Text("Saved draft text can appear in Assistant’s Local work preview. Saving fetches no message body; it stores the draft text and source metadata you review. Review recipients and current conversation in Gmail before responding. Browser account routing remains unverified.").font(.caption).foregroundStyle(.secondary)
                    if let error = model.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 280, maxHeight: 500)
            HStack {
                if session.existing != nil { Button("Delete draft…", role: .destructive) { deleting = true } }
                Button("Copy text") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }.disabled(text.isEmpty)
                Spacer()
                Button("Cancel") { model.emailDraftEditor = nil }.keyboardShortcut(.cancelAction)
                Button("Save locally") { model.saveEmailDraft(session, text: text) }.keyboardShortcut(.defaultAction).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.utf8.count > 16_000)
            }
        }.padding(24).frame(width: 520)
        .onAppear { text = session.existing?.text ?? ""; model.error = nil }
        .confirmationDialog("Delete this saved local draft?", isPresented: $deleting) {
            Button("Delete local draft", role: .destructive) { model.saveEmailDraft(session, text: "", deleting: true) }
        } message: { Text("Project links, follow-ups and reply tracking are kept. Gmail is unchanged. Guarded organization Undo is available.") }
    }
}

struct NativeEmailDraftList: View {
    @ObservedObject var model: NativeWorkflowModel
    let query: String
    private var drafts: [(id: String, draft: EmailReplyDraft)] { model.emailDrafts.filter { query.isEmpty || ($0.draft.subject+" "+$0.draft.sender).localizedCaseInsensitiveContains(query) } }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Unsent local drafts").font(.title2).fontWeight(.semibold)
                Text("Reviewed reply wording and original links, available offline. These are not Gmail drafts, a sent-mail history or proof that you replied.").foregroundStyle(.secondary)
                if drafts.isEmpty { ContentUnavailableView("No matching local drafts", systemImage: "square.and.pencil", description: Text("Choose a fresh email in Assistant → Sources and context, then Draft reply locally… or use Save email draft for selected email to <text>.")) }
                ForEach(drafts, id: \.id) { row in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(row.draft.subject).font(.headline).textSelection(.enabled)
                        Text("From "+row.draft.sender+" · saved "+row.draft.updatedAt.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        Text(row.draft.text).lineLimit(3).textSelection(.enabled)
                        if let project = model.project(model.context(row.id).projectID) { Label(project.name, systemImage: "folder").font(.caption) }
                        HStack {
                            Button("Review / edit") { model.openSavedEmailDraft(row.id) }.buttonStyle(.borderedProminent)
                            Button("Open original email") { model.open(row.draft.sourceURL) }
                            Button("Context & follow-up") { model.organizingItem = model.workItems.first { $0.id == row.id } }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(16).background(.background, in: RoundedRectangle(cornerRadius: 10))
                }
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
