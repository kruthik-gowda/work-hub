import AppKit
import SwiftUI

/// Shared by the status item, native menus and capture window. No source text.
struct CapturePresentation {
    let state: String
    var canPause: Bool { state == "Listening" }
    var canStop: Bool { state == "Listening" || state == "Preparing" }
    var showsActivity: Bool { canStop || state == "Stopping" || state == "Paused" }
    var symbol: String {
        switch state { case "Listening": "waveform"; case "Preparing", "Stopping": "hourglass"; case "Paused": "pause.circle"; default: "square.grid.2x2.fill" }
    }
    var label: String {
        switch state { case "Preparing": "Preparing · not listening"; case "Listening": "Listening on this Mac"; case "Stopping": "Finishing transcript"; case "Paused": "Paused · not listening"; default: "Not listening" }
    }
}

struct QuickAccessActions {
    var ask: () -> Void
    var addTask: () -> Void
    var meetingNotes: () -> Void
    var savedNotes: () -> Void
    var settings: () -> Void
}

struct QuickAccessView: View {
    @ObservedObject var capture: MeetingAssistant
    let actions: QuickAccessActions
    var body: some View {
        VStack(spacing: 10) {
            Button(action: actions.ask) { Label("Ask Work Hub", systemImage: "sparkles").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).controlSize(.large)
            HStack(spacing: 8) {
                Button(action: actions.addTask) { Label("Add task", systemImage: "plus").frame(maxWidth: .infinity) }
                Button(action: actions.meetingNotes) { Label("Meeting notes", systemImage: "waveform").frame(maxWidth: .infinity) }
            }.buttonStyle(.bordered).controlSize(.large)
            let presentation = CapturePresentation(state: capture.state)
            if presentation.showsActivity || !capture.text.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(presentation.label, systemImage: presentation.symbol).font(.caption).fontWeight(.medium)
                            .foregroundStyle(capture.state == "Listening" ? .red : .secondary)
                        Spacer(minLength: 4)
                        Text(capture.elapsedLabel).font(.caption.monospacedDigit())
                    }
                    HStack {
                        Button("Open notes", action: capture.revealCurrentSession)
                        Spacer(minLength: 0)
                        if presentation.canPause { Button("Pause") { capture.stop(paused: true) } }
                        if presentation.canStop { Button("Stop") { capture.stop() } }
                    }.controlSize(.small)
                    if !presentation.showsActivity { Text("Temporary notes are kept until you clear them.").font(.caption2).foregroundStyle(.secondary) }
                }.padding(10).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack {
                Button("Saved notes", action: actions.savedNotes)
                Spacer()
                Button(action: actions.settings) { Image(systemName: "gearshape").accessibilityLabel("Settings") }
                    .help("Settings · ⌘,")
            }.buttonStyle(.borderless).font(.callout)
        }
    }
}

struct MeetingCaptureHeader: View {
    @ObservedObject var model: MeetingAssistant
    var showSettings: () -> Void
    var body: some View {
        let presentation = CapturePresentation(state: model.state)
        let needsSpeech = model.speechBackend == .whisper && model.whisperFolder.isEmpty
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: model.purpose == .meeting ? "waveform" : "mic").font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.title).font(.headline).lineLimit(1)
                    Text(presentation.label).font(.caption).foregroundStyle(model.state == "Listening" ? .red : .secondary)
                }
                Spacer(minLength: 4)
                Text(model.elapsedLabel).monospacedDigit().font(.callout)
                Button(model.compact ? "Expand" : "Compact", action: model.toggleCompact).controlSize(.small)
                    .disabled(!model.active && !model.compact)
            }
            HStack(spacing: 8) {
                Button(needsSpeech ? "Set up speech…" : model.state == "Paused" ? "Resume…" : model.purpose == .meeting ? "Choose meeting audio…" : "Start microphone") { if needsSpeech { showSettings() } else { model.start() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.active || model.busy || (!needsSpeech && model.purpose == .meeting && !model.participantConsent))
                    .help(model.purpose == .meeting && !model.participantConsent ? "Confirm participant permission below before choosing audio." : "You choose the audio input; capture never starts automatically.")
                Button("Pause") { model.stop(paused: true) }.disabled(!presentation.canPause)
                Button("Stop") { model.stop() }.disabled(!presentation.canStop).keyboardShortcut(".", modifiers: .command)
                Spacer(minLength: 0)
                Button(action: showSettings) { Image(systemName: "slider.horizontal.3").accessibilityLabel("Speech and summary settings") }
                    .help("Speech and summary settings").disabled(model.active || model.busy)
            }
            Text((model.speechBackend == .whisper ? model.whisperLanguage.label : "Apple English")+" · "+model.summaryLanguage.label+" summaries · "+(model.purpose != .meeting || model.includeMicrophone ? "Microphone included" : "Meeting app only"))
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }.padding(16).background(.bar)
    }
}
