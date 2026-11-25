import AppKit
import SwiftUI
import WorkHubCore
import CryptoKit
private typealias MeetingViewState<Value> = SwiftUI.State<Value>

@MainActor
final class MeetingAssistant: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = MeetingAssistant()
    enum Purpose { case meeting, task, question }
    enum SpeechBackend: String, CaseIterable { case whisper, appleEnglish
        var label: String { self == .whisper ? "Whisper · English + Hindi · open source" : "Apple speech · English · proprietary" }
    }
    enum SummaryBackend: String, CaseIterable { case ollama, apple
        var label: String { self == .ollama ? "Ollama · local models" : "Apple · on-device" }
    }
    let modelSetup: LocalModelSetup
    var modelTransport: LocalModelHTTP.Transport = LocalModelHTTP.read
    private let projectLoader: () throws -> [WorkProject]
    @Published var summaryBackend: SummaryBackend { didSet { speechDefaults.set(summaryBackend.rawValue,forKey:"workHubMeetingBackendV1"); invalidateAnalysisModel() } }
    @Published var summaryLanguage: MeetingSummaryLanguage { didSet { speechDefaults.set(summaryLanguage.rawValue,forKey:"workHubMeetingSummaryLanguageV1"); invalidateAnalysisModel() } }
    @Published var romanizedTranscript: Bool { didSet { speechDefaults.set(romanizedTranscript,forKey:"workHubRomanizedTranscriptV1") } }
    @Published private(set) var summaryModel: LocalOllamaMeetingModel?
    @Published var modelSetupPresented = false
    private var analysisRevision = UUID()
    private var analysisCacheModel: String?
    private var previewModel: String?
    var summaryIdentity: String { (summaryBackend == .apple ? "apple-system" : "ollama:"+(summaryModel?.id ?? "unselected"))+"|language:"+summaryLanguage.rawValue }
    var summaryLabel: String { summaryBackend == .apple ? "Apple on-device" : summaryModel.map { "Ollama · "+$0.name+" · "+$0.digest.prefix(8) } ?? "Ollama · choose a local model" }
    var summaryChoices: [LocalOllamaMeetingModel] { modelSetup.models+(summaryModel.map { modelSetup.models.contains($0) ? [] : [$0] } ?? []) }
    func chooseSummaryModel(_ id: String) {
        guard !active, !busy, let model = summaryChoices.first(where:{ $0.id == id }) else { return }
        summaryModel = model; speechDefaults.set(try? JSONEncoder().encode(model),forKey:"workHubMeetingOllamaModelV1"); invalidateAnalysisModel()
    }
    private func invalidateAnalysisModel() {
        analysisOperation?.cancel(); analysisRevision = UUID(); analysisCacheModel = nil
        analysisCache = .init(); rollupCache = [:]; drafts = []; sectionSummaries = []; accepted = []
        if !manualSummaryMode { meetingSummary = "" }
        summaryIsCurrent = false; reviewedText = ""; analysisCoverage = text.isEmpty ? "Ready for your notes" : "Model changed · reanalyze the retained text"
    }
    func useInstalledSpeech() {
        guard !active, !busy, let folder = modelSetup.installedSpeech else { return }
        whisperFolder = folder.path; speechDefaults.set(folder.path,forKey:"workHubWhisperFolderV1")
        speechSetupStatus = "Verified installed model selected. Your saved language choice was kept. Check model before capture and review recognition errors."
    }
    private let speechDefaults: UserDefaults
    @Published var speechBackend: SpeechBackend { didSet { speechDefaults.set(speechBackend.rawValue,forKey:"workHubSpeechBackendV1") } }
    @Published var whisperLanguage: LocalWhisperLanguage { didSet { speechDefaults.set(whisperLanguage.rawValue,forKey:"workHubWhisperLanguageV1") } }
    @Published private(set) var whisperFolder: String
    @Published var speechSetupStatus = "Select local model assets. No automatic download, cloud fallback or listening."
    init(defaults: UserDefaults = .standard, modelSetup: LocalModelSetup? = nil, projectLoader: @escaping () throws -> [WorkProject] = { try WorkOrganizationStore.applicationStore().load().projects.filter { !$0.archived } }) {
        speechDefaults = defaults; self.modelSetup = modelSetup ?? .shared; self.projectLoader = projectLoader
        summaryBackend = SummaryBackend(rawValue:defaults.string(forKey:"workHubMeetingBackendV1") ?? "") ?? .ollama
        summaryLanguage = MeetingSummaryLanguage(rawValue: defaults.string(forKey:"workHubMeetingSummaryLanguageV1") ?? "") ?? .english
        romanizedTranscript = defaults.bool(forKey:"workHubRomanizedTranscriptV1")
        if let data = defaults.data(forKey:"workHubMeetingOllamaModelV1"), let decoded = try? JSONDecoder().decode(LocalOllamaMeetingModel.self,from:data), let checked = try? LocalOllamaMeetingModel(name:decoded.name,digest:decoded.digest) { summaryModel = checked }
        else { summaryModel = nil }
        speechBackend = SpeechBackend(rawValue:defaults.string(forKey:"workHubSpeechBackendV1") ?? "") ?? .whisper
        whisperLanguage = LocalWhisperLanguage(rawValue:defaults.string(forKey:"workHubWhisperLanguageV1") ?? "") ?? .englishHindi
        whisperFolder = defaults.string(forKey:"workHubWhisperFolderV1") ?? ""
        super.init()
    }
    func chooseWhisperFolder() {
        guard !active, !busy else { return }
        let picker = NSOpenPanel(); picker.canChooseFiles = false; picker.canChooseDirectories = true; picker.allowsMultipleSelection = false
        picker.message = "Select an already downloaded multilingual Whisper Core ML folder, including its tokenizer. Nothing is uploaded."
        guard picker.runModal() == .OK, let folder = picker.url else { return }
        do {
            let checked = try LocalWhisperAssets(folder:folder)
            whisperFolder = checked.folder.path; speechDefaults.set(whisperFolder,forKey:"workHubWhisperFolderV1")
            speechSetupStatus = "Local files selected. Check model to verify compatibility before capture. No audio has started."
        } catch { speechSetupStatus = LocalWhisperSetupError.incomplete.localizedDescription }
    }
    func checkWhisperModel() {
        guard !active, !busy else { return }
        guard !whisperFolder.isEmpty else { speechSetupStatus = "Choose the local multilingual model folder first."; return }
        busy = true; speechSetupStatus = "Checking local model and tokenizer; no microphone or meeting audio…"
        operation = Task { [weak self] in
            guard let self else { return }
            defer { self.busy = false }
            do {
                let assets = try LocalWhisperAssets(folder:URL(fileURLWithPath:self.whisperFolder))
                let session = try await OfflineWhisperSession.load(assets:assets,language:self.whisperLanguage)
                await session.unload()
                self.speechSetupStatus = "Multilingual local model loaded and unloaded successfully. Recognition accuracy still needs a real English/Hindi sample. Nothing is listening."
            } catch { self.speechSetupStatus = error is CancellationError ? "Model check cancelled. Nothing is listening." : (error as? LocalWhisperSetupError)?.localizedDescription ?? LocalWhisperSetupError.unavailable.localizedDescription }
        }
    }
    @Published var purpose: Purpose = .meeting
    @Published var title = "Meeting notes"
    @Published var text = ""
    @Published var partial: [String: String] = [:]
    @Published var state = "Idle"
    @Published var status = "Nothing is listening. Start capture explicitly, or paste your own notes."
    @Published var participantConsent = false
    @Published var includeMicrophone = false
    @Published var drafts: [MeetingActionDraft] = []
    @Published var sectionSummaries: [String] = []
    @Published var accepted = Set<Int>()
    @Published var previewPresented = false
    @Published var preview = ""
    @Published var busy = false
    @Published var compact = false
    @Published var runningNotes = false
    @Published var meetingSummary = ""
    @Published var analysisCoverage = "Not analyzed"
    @Published var elapsedSeconds: TimeInterval = 0
    @Published var projects: [WorkProject] = []
    @Published var projectSelections: [String: UUID] = [:]
    @Published var unassignedChoices = Set<String>()
    @Published var confirmedCommitments = Set<String>()
    @Published var proposalPage = 0
    @Published var captureWarnings: [String] = []
    @Published var speechUnderPressure = false
    @Published var audioInputs: [LocalCaptureInputStatus] = []
    @Published var saveNotesPresented = false
    @Published var notesToSave: SavedMeetingNote?
    @Published var manualSummaryMode = false
    @Published var manualSummaryReviewed = false
    @Published var saveNotesError: String?
    @Published var summaryIsCurrent = false
    @Published var taskPriorities: [String: DailyTaskPriority] = [:]
    private var expectedSavedNote: SavedMeetingNote?
    private var panel: NSPanel?
    private var capture: AnyObject?
    private var operation: Task<Void, Never>?
    private var analysisOperation: Task<Void, Never>?
    private var runningTimer: Timer?
    private var lastRunningAnalysisAt = Date.distantPast
    private var startedAt: Date?
    private var recordedSeconds: TimeInterval = 0
    private var analysisCache = MeetingAnalysisCache()
    private var rollupCache: [String: LongMeetingReview.Note] = [:]
    private var acceptedDrafts: [String: UUID] = [:]
    private var sessionID = UUID()
    private var generation = UUID()
    private var reviewedText = ""
    private var captureLimitReached = false
    private var selectedMeetingID: String?
    private var acceptedTaskIDs: [Int: UUID] = [:]
    private var observers: [NSObjectProtocol] = []
    var onTasksChanged: () -> Void = {}
    var onTaskCaptured: (DailyTask) -> Void = { _ in }
    var onQuestion: ((String) -> Void)?
    var onNotesSaved: (SavedMeetingNote, MeetingNotesUndo) -> Void = { _, _ in }
    var active: Bool { ["Preparing", "Listening", "Stopping"].contains(state) }
    var minimumContentSize: NSSize { NSSize(width:560,height:compact ? 200 : 540) }
    var captureWindowLevel: NSWindow.Level { compact ? .floating : .normal }
    var fullText: String { text + partial.keys.sorted().compactMap { key in partial[key].flatMap { $0.isEmpty ? nil : "\n[\(key) · provisional] \($0)" } }.joined() }
    var visibleTranscript: String { String(fullText.suffix(8_000)) }
    var elapsedLabel: String { String(format: "%02d:%02d:%02d", Int(elapsedSeconds)/3600, Int(elapsedSeconds)/60%60, Int(elapsedSeconds)%60) }
    func didRestoreLocalWork() {
        guard !active, !busy else { return }
        accepted = []; acceptedTaskIDs = [:]; acceptedDrafts = [:]
        projectSelections = [:]; unassignedChoices = []; confirmedCommitments = []
        notesToSave = nil; saveNotesPresented = false; expectedSavedNote = nil
        reloadProjects()
        status = "Local work was restored. Choose projects and confirm commitments again; temporary meeting text was kept."
    }
    func reloadProjects() { projects = (try? projectLoader()) ?? [] }

    func revealCurrentSession() {
        if let panel { panel.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true) }
        else { present(purpose:purpose,title:title,meetingID:selectedMeetingID,onQuestion:onQuestion) }
    }

    func present(purpose: Purpose, title: String? = nil, meetingID: String? = nil, onQuestion: ((String) -> Void)? = nil) {
        let changesSession = self.purpose != purpose || (meetingID != nil && meetingID != selectedMeetingID) || (title != nil && title != self.title)
        if (active || busy) && changesSession { panel?.makeKeyAndOrderFront(nil); status = "Stop the current capture or analysis before switching its purpose or meeting."; return }
        if !text.isEmpty && changesSession {
            let alert = NSAlert(); alert.messageText = "Start a new temporary notes session?"
            alert.informativeText = "This clears the previous temporary transcript and suggestions. Tasks you already accepted stay in Today. Copy any notes you want to retain first."
            alert.addButton(withTitle: "Keep current notes"); alert.addButton(withTitle: "Clear and start new")
            guard alert.runModal() == .alertSecondButtonReturn else { panel?.makeKeyAndOrderFront(nil); return }
            clear()
        }
        if changesSession { participantConsent = false }
        if changesSession { selectedMeetingID = meetingID }
        if self.purpose != purpose { self.purpose = purpose; clear() }
        self.title = title ?? (purpose == .meeting && !text.isEmpty ? self.title : purpose == .meeting ? "Meeting notes" : purpose == .task ? "Speak a task" : "Speak a question")
        self.onQuestion = onQuestion
        reloadProjects()
        if panel == nil {
            let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 700), styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.level = captureWindowLevel; window.isFloatingPanel = compact; window.hidesOnDeactivate = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.contentMinSize = minimumContentSize
            let host = NSHostingController(rootView: MeetingAssistantView(model: self))
            host.sizingOptions = []
            window.contentViewController = host
            window.setContentSize(NSSize(width: 620, height: 700))
            window.delegate = self; window.center(); panel = window
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.stop() } })
            observers.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.stop() } })
        }
        panel?.title = self.title; panel?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        let wasCapturing = active
        stop(); operation?.cancel(); analysisOperation?.cancel()
        // Stop owns finalization and its generation. Keep final accepted text even
        // when the panel closes; late callbacks from older sessions stay rejected.
        if !wasCapturing { generation = UUID() }
        return true
    }
    func clear() {
        guard !active, !busy else { return }
        text = ""; partial = [:]; drafts = []; sectionSummaries = []; accepted = []; acceptedTaskIDs = [:]; sessionID = UUID(); generation = UUID(); participantConsent = false; includeMicrophone = false; captureLimitReached = false
        runningTimer?.invalidate(); runningTimer = nil; startedAt = nil; recordedSeconds = 0; elapsedSeconds = 0
        analysisCache = .init(); rollupCache = [:]; acceptedDrafts = [:]; meetingSummary = ""; analysisCoverage = "Not analyzed"; projectSelections = [:]; unassignedChoices = []; confirmedCommitments = []; proposalPage = 0; runningNotes = false
        captureWarnings = []; speechUnderPressure = false; audioInputs = []
        saveNotesPresented = false; notesToSave = nil; expectedSavedNote = nil; manualSummaryMode = false; manualSummaryReviewed = false
        summaryIsCurrent = false; taskPriorities = [:]
        status = "Temporary text cleared. Accepted Today tasks are retained."; state = "Idle"; compact = false
        panel?.contentMinSize = minimumContentSize
        panel?.isFloatingPanel = compact; panel?.level = captureWindowLevel
        panel?.setContentSize(NSSize(width: 620, height: 700))
    }
    func toggleCompact() {
        compact.toggle()
        panel?.contentMinSize = minimumContentSize
        panel?.isFloatingPanel = compact; panel?.level = captureWindowLevel
        panel?.setContentSize(NSSize(width: 620, height: compact ? 240 : 700))
    }
    func cancelAnalysis() {
        if analysisOperation != nil { if active { runningNotes = false }; analysisOperation?.cancel() }
        else {
            operation?.cancel()
            if busy { speechSetupStatus = "Cancellation requested. The current system model-loading step may finish before cleanup. No audio starts from a model check." }
        }
    }
    func installSpeech() {
        guard !active, !busy else { return }
        guard #available(macOS 26.0, *) else { status = "On-device live transcription requires macOS 26 or later. Pasted notes still work."; return }
        busy = true; status = "Preparing Apple's English speech assets. Audio is not captured or uploaded."
        operation = Task { [weak self] in
            do { try await LocalAudioCapture.installSpeechAssets(); self?.status = "Local English speech model is ready." }
            catch { self?.status = "Speech model setup failed. Check the network and available storage." }
            self?.busy = false
        }
    }
    func start() {
        guard !active, !busy else { return }
        guard text.utf8.count < MeetingActionReview.maximumTranscriptBytes else { status = "The 2 MB temporary-text limit is full. Copy/review your notes, then start a new session. No time-based three-hour cutoff is used."; return }
        guard purpose != .meeting || participantConsent else { status = "Confirm that meeting participants know and recording is permitted before capture."; return }
        guard #available(macOS 26.0, *) else { status = "Live local transcription requires macOS 26 or later. You can paste your own notes instead."; return }
        let assets: LocalWhisperAssets?
        do {
            if speechBackend == .whisper {
                guard !whisperFolder.isEmpty else { status = "Choose a local multilingual Whisper model folder first. Recording has not started."; return }
                assets = try LocalWhisperAssets(folder:URL(fileURLWithPath:whisperFolder))
            } else { assets = nil }
        } catch { status = LocalWhisperSetupError.incomplete.localizedDescription; return }
        let recorder = LocalAudioCapture(whisperAssets:assets,language:whisperLanguage); capture = recorder
        let sourceOffset = recordedSeconds
        let speechWarning = speechBackend == .whisper ? "Whisper language mode: "+whisperLanguage.label+"; word ranges are approximate input-audio times. Mixed English/Hindi, names and boundary words need review; speakers are not identified." : "Apple English recognition; time labels describe result arrival, not exact spoken-word timing. Hindi is not supported by this selected path."
        if !captureWarnings.contains(speechWarning) { captureWarnings.append(speechWarning) }
        speechUnderPressure = false; audioInputs = []
        summaryIsCurrent = false
        let expected = UUID(); generation = expected; state = "Preparing"
        recorder.onText = { [weak self] source, value, final, range in
            guard let self, self.generation == expected else { return }
            if final {
                let timestamp = self.recordedSeconds + (self.startedAt.map { Date.now.timeIntervalSince($0) } ?? 0)
                let position = range.map { "~+\(Int(sourceOffset+$0.start))–\(Int(sourceOffset+$0.end))s input audio" } ?? "+\(Int(timestamp))s arrival"
                let uncertain = range?.uncertain == true ? " · recognition uncertain" : ""
                self.text += "\n[\(source) · \(position)\(uncertain)] \(value)"; self.partial[source] = nil
            } else { self.partial[source] = value }
            if self.fullText.utf8.count > MeetingActionReview.maximumTranscriptBytes {
                self.captureLimitReached = true
                let warning = "The temporary text limit was reached; later speech was not retained."
                if !self.captureWarnings.contains(warning) { self.captureWarnings.append(warning) }
                self.stop()
            }
        }
        recorder.onFailure = { [weak self] message in
            guard let self, self.generation == expected else { return }
            if !self.captureWarnings.contains(message) { self.captureWarnings.append(message) }
            self.stop(); self.status = message
        }
        recorder.onWarning = { [weak self] message in
            guard let self, self.generation == expected else { return }
            if !self.captureWarnings.contains(message) { self.captureWarnings.append(message) }
        }
        recorder.onSpeechPressure = { [weak self] high in
            guard let self, self.generation == expected else { return }
            self.speechUnderPressure = high
            if high { self.analysisOperation?.cancel(); self.status = "Speech capture has priority. Running AI notes are paused until transcription catches up." }
        }
        status = speechBackend == .whisper ? "Loading local Whisper assets before requesting audio. Nothing is listening yet…" : "Preparing the selected Apple English speech path…"
        operation = Task { [weak self] in
            do {
                guard let self else { return }
                if self.purpose == .meeting { try await recorder.chooseMeetingAudio(includeMicrophone: self.includeMicrophone) }
                else { try await recorder.startMicrophone() }
                guard self.generation == expected, !Task.isCancelled else { await recorder.stop(); return }
                self.state = "Listening"; self.status = self.speechBackend == .whisper ? "Listening locally. First text arrives after about 30 seconds plus processing; Stop also finishes a shorter window. No audio is saved." : "Listening locally · no audio is saved. Use Pause or Stop at any time."
                self.startedAt = .now
                self.configureRunningNotes()
            } catch {
                await recorder.stop()
                guard let self, self.generation == expected else { return }
                self.capture = nil; self.state = "Idle"
                self.status = error is CancellationError ? "Capture cancelled. Nothing is listening." : error.localizedDescription
            }
        }
    }
    func stop(paused: Bool = false) {
        guard active, state != "Stopping" else { return }
        if state == "Preparing" { generation = UUID() }
        operation?.cancel(); analysisOperation?.cancel(); runningTimer?.invalidate(); runningTimer = nil
        if let startedAt { recordedSeconds += Date.now.timeIntervalSince(startedAt); self.startedAt = nil; elapsedSeconds = recordedSeconds }
        state = "Stopping"
        let recorder = capture; capture = nil
        Task { [weak self] in
            var inputs: [LocalCaptureInputStatus] = []
            if #available(macOS 26.0, *), let recorder = recorder as? LocalAudioCapture { await recorder.stop(); inputs = recorder.inputStatuses }
            guard let self else { return }
            self.audioInputs = inputs
            self.text = self.fullText; self.partial = [:]; self.generation = UUID()
            if self.text.utf8.count > MeetingActionReview.maximumTranscriptBytes {
                var bounded = "", bytes = 0
                for character in self.text {
                    let cost = String(character).utf8.count
                    if bytes+cost > MeetingActionReview.maximumTranscriptBytes { break }
                    bounded.append(character); bytes += cost
                }
                self.text = bounded
            }
            self.state = paused ? "Paused" : "Stopped"
            self.speechUnderPressure = false
            self.status = self.captureLimitReached ? "The 2 MB temporary-text limit was reached. Capture stopped; the final segment may be incomplete. Copy/review these notes before starting another session." : paused ? "Paused · nothing is listening. Notes and successful analysis are retained; Start opens a fresh capture selection." : self.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "No reliable transcript was produced. Check the input levels and warnings below. Select the app actually playing the meeting audio; a shared window alone does not prove audio is arriving. No summary or task was created." : "Stopped · review and correct the temporary transcript, then analyze or retry remaining sections."
        }
    }
    func prepareReview() {
        guard !active, !busy else { return }
        do {
            let chunks = try MeetingActionReview.chunks(text: text)
            preview = try chunks.enumerated().map { "SECTION \($0.offset+1) OF \(chunks.count)\n" + (try MeetingActionReview.prompt(text: $0.element,language:summaryLanguage)) }.joined(separator: "\n\n")
            preview = summaryLabel+"\n"+(summaryBackend == .ollama ? OllamaMeetingReasoner.instructions+"\n\n" : "")+preview
            previewModel = summaryIdentity
            previewPresented = true
        } catch { status = error.localizedDescription }
    }
    private func configureRunningNotes() {
        runningTimer?.invalidate()
        lastRunningAnalysisAt = .now
        runningTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.elapsedSeconds = self.recordedSeconds + (self.startedAt.map { Date.now.timeIntervalSince($0) } ?? 0)
                if #available(macOS 26.0, *), let recorder = self.capture as? LocalAudioCapture { self.audioInputs = recorder.inputStatuses }
                if Date.now.timeIntervalSince(self.lastRunningAnalysisAt) >= 30, self.state == "Listening", self.runningNotes, self.purpose == .meeting, !self.busy, !self.speechUnderPressure, !self.text.isEmpty {
                    self.lastRunningAnalysisAt = .now
                    self.analyzeSections(includeTail: false)
                }
            }
        }
    }
    func analyze() {
        previewPresented = false
        guard !active, !busy else { return }
        guard previewModel == summaryIdentity else { status = "The summary model or output language changed. Review its exact input again before analysis."; return }
        analyzeSections(includeTail: true)
    }
    private func analyzeSections(includeTail: Bool) {
        guard !busy else { return }
        let backend = summaryBackend, selected = summaryModel, language = summaryLanguage, expectedModel = summaryIdentity, expectedRevision = analysisRevision
        if backend == .apple {
            guard #available(macOS 26.0, *), OnDeviceFoundationModelAssistant.isAvailable else { status = "Apple's on-device model is unavailable. Choose an installed local Ollama model or review a manual summary. No fallback was used."; return }
        } else if selected == nil { status = "Choose an installed Ollama model in summary setup first. No transcript was sent and no fallback was used."; return }
        if analysisCacheModel != expectedModel { analysisCache = .init(); rollupCache = [:]; analysisCacheModel = expectedModel }
        let input = text, expectedSession = sessionID
        let sections: [LongMeetingReview.Section]
        do { sections = try LongMeetingReview.sections(text: input, includeTail: includeTail) }
        catch { status = error.localizedDescription; return }
        guard !sections.isEmpty else { analysisCoverage = "Collecting the first complete section; no model input yet."; return }
        analysisCache.retain(sections)
        summaryIsCurrent = false
        busy = true; reloadProjects()
        analysisOperation = Task { [weak self] in
            guard let self else { return }
            defer { self.busy = false; self.analysisOperation = nil }
            var completed: [(LongMeetingReview.Section, MeetingActionReview.Report)] = []
            var failed: [Int] = []
            do {
                if let selected, backend == .ollama { try await selected.validate(using:self.modelTransport) }
                guard self.summaryIdentity == expectedModel, self.analysisRevision == expectedRevision else { throw CancellationError() }
                for section in sections {
                    try Task.checkCancellation()
                    guard self.sessionID == expectedSession, self.summaryIdentity == expectedModel, self.analysisRevision == expectedRevision else { throw CancellationError() }
                    if let report = self.analysisCache.report(for: section) { completed.append((section, report)) }
                    else {
                        self.status = "Analyzing section \(section.number) of \(sections.count) on this Mac…"
                        do {
                            let report: MeetingActionReview.Report
                            if backend == .ollama, let selected { report = try await OllamaMeetingReasoner.actions(model:selected,text:section.text,language:language,using:self.modelTransport) }
                            else if #available(macOS 26.0, *) { report = try await OnDeviceFoundationModelAssistant.meetingActions(text:section.text,language:language) }
                            else { throw LocalModelError.unavailable }
                            guard self.sessionID == expectedSession, self.summaryIdentity == expectedModel, self.analysisRevision == expectedRevision else { throw CancellationError() }
                            self.analysisCache.remember(report, for: section)
                            completed.append((section, report))
                        } catch is CancellationError { throw CancellationError() }
                        catch let error as LocalModelError where error == .changed || error == .unavailable { throw error }
                        catch { failed.append(section.number) }
                    }
                    self.sectionSummaries = completed.map { "Section \($0.0.number): "+$0.1.summary+($0.1.discardedActions > 0 ? "\n\($0.1.discardedActions) task proposal(s) rejected for unsupported/status-only evidence, duplicate or invalid format. Review the remaining proposals." : "") }
                    self.analysisCoverage = "\(completed.count) of \(sections.count) sections analyzed" + (includeTail ? "" : " · changing tail waits for the next section or Stop")
                }
                try Task.checkCancellation()
                guard self.sessionID == expectedSession, self.summaryIdentity == expectedModel, self.analysisRevision == expectedRevision else { throw CancellationError() }
                var seen = Set<String>()
                self.drafts = completed.flatMap { $0.1.actions }.filter { seen.insert(LongMeetingReview.actionIdentity($0)).inserted }
                for draft in self.drafts {
                    let key = LongMeetingReview.actionIdentity(draft), matches = self.choices(for: draft)
                    if self.projectSelections[key] == nil, !self.unassignedChoices.contains(key), matches.count == 1 { self.projectSelections[key] = matches[0].projectID }
                }
                self.proposalPage = min(self.proposalPage, max(0, (self.drafts.count-1)/20))
                self.refreshAcceptedRows()
                self.reviewedText = includeTail ? input : ""
                if includeTail && failed.isEmpty {
                    var nodes = completed.map { section, report in
                        LongMeetingReview.Note(id: Self.digest(section.id+"|"+report.summary), text: report.summary, sections: [section.number])
                    }
                    var level = 0
                    while nodes.count > 1 {
                        var next: [LongMeetingReview.Note] = []
                        let batches = try LongMeetingReview.reductionBatches(nodes)
                        for (index, group) in batches.enumerated() {
                            try Task.checkCancellation()
                            if group.count == 1 { next.append(group[0]); continue }
                            let id = Self.digest(group.map(\.id).joined(separator: "|"))
                            if let cached = self.rollupCache[id] { next.append(cached); continue }
                            self.status = "Combining complete meeting notes · level \(level+1), group \(index+1) of \(batches.count)…"
                            let note: LongMeetingReview.Note
                            if backend == .ollama, let selected { note = try await OllamaMeetingReasoner.summary(model:selected,notes:group,id:id,language:language,using:self.modelTransport) }
                            else if #available(macOS 26.0, *) { note = try await OnDeviceFoundationModelAssistant.meetingSummary(notes:group,id:id,language:language) }
                            else { throw LocalModelError.unavailable }
                            try Task.checkCancellation()
                            self.rollupCache[id] = note; next.append(note)
                        }
                        nodes = next; level += 1
                    }
                    try Task.checkCancellation()
                    if let selected, backend == .ollama { try await selected.validate(using:self.modelTransport) }
                    guard self.summaryIdentity == expectedModel, self.analysisRevision == expectedRevision else { throw CancellationError() }
                    self.meetingSummary = nodes.first?.text ?? ""; self.summaryIsCurrent = self.text == input
                } else { self.meetingSummary = "" }
                self.analysisCoverage = "\(completed.count) of \(sections.count) sections analyzed · \(input.utf8.count.formatted()) temporary UTF-8 bytes" + (failed.isEmpty ? (includeTail ? " · complete input processed" : " · live tail pending") : " · retry sections "+failed.map(String.init).joined(separator: ", "))
                self.analysisCoverage += " · "+self.summaryLabel
                let discarded = completed.reduce(0) { $0+$1.1.discardedActions }
                self.analysisCoverage += discarded > 0 ? " · \(discarded) task proposal(s) rejected" : ""
                self.status = failed.isEmpty ? (includeTail ? "Review the summary, exact task evidence and project choice. Only individually accepted actions are saved." : "Running local notes updated. Capture continues; stop and review before adding tasks.") : "Some sections need retry. Successful sections are retained; no tasks were saved automatically."
            } catch is CancellationError { self.status = "Analysis paused. Successful sections remain cached; retry continues from them. No tasks were saved automatically." }
            catch let error as LocalModelError {
                self.invalidateAnalysisModel(); self.status = error.localizedDescription+" Temporary text and accepted tasks are retained."
            }
            catch { self.status = "Section notes are retained, but the combined summary needs retry. "+error.localizedDescription }
        }
    }
    private static func digest(_ value: String) -> String { SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined() }
    private func refreshAcceptedRows() {
        accepted = Set(drafts.indices.filter { acceptedDrafts[LongMeetingReview.actionIdentity(drafts[$0])] != nil })
        acceptedTaskIDs = Dictionary(uniqueKeysWithValues: drafts.enumerated().compactMap { index, draft in acceptedDrafts[LongMeetingReview.actionIdentity(draft)].map { (index, $0) } })
    }
    func choices(for draft: MeetingActionDraft) -> [LongMeetingReview.ProjectChoice] { LongMeetingReview.projectChoices(draft: draft, meetingTitle: title, projects: projects) }
    func chooseProject(_ id: UUID?, draft: MeetingActionDraft) {
        let key = LongMeetingReview.actionIdentity(draft)
        if let id { projectSelections[key] = id; unassignedChoices.remove(key) }
        else { projectSelections[key] = nil; unassignedChoices.insert(key) }
    }
    func prepareSaveNotes() {
        guard !active, !busy, !meetingSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard (summaryIsCurrent && reviewedText == text) || (manualSummaryMode && manualSummaryReviewed) else { status = "The transcript changed. Reanalyze it, or explicitly review a manual summary against the current text."; return }
        do {
            expectedSavedNote = try MeetingNotesStore.applicationStore().load().notes.first { $0.id == sessionID }
            notesToSave = SavedMeetingNote(id: sessionID, createdAt: expectedSavedNote?.createdAt ?? .now, title: title, meetingOccurrenceID: selectedMeetingID, summary: meetingSummary.trimmingCharacters(in: .whitespacesAndNewlines), sectionNotes: sectionSummaries, captureWarnings: captureWarnings, processingCoverage: (manualSummaryMode ? "Manual summary reviewed by you; AI section coverage: "+analysisCoverage : analysisCoverage)+(manualSummaryMode ? " · selected configuration (manual summary): " : " · analysis identity: ")+summaryIdentity, acceptedTaskIDs: Array(Set(acceptedDrafts.values)).sorted { $0.uuidString < $1.uuidString })
            saveNotesError = nil
            saveNotesPresented = true
        } catch { status = error.localizedDescription }
    }
    func saveNotes() {
        guard let note = notesToSave, !active, !busy else { return }
        do {
            let undo = try MeetingNotesStore.applicationStore().save(note, expected: expectedSavedNote)
            expectedSavedNote = note; saveNotesPresented = false; notesToSave = nil
            onNotesSaved(note, undo); onTasksChanged()
            status = "Reviewed notes saved locally. Raw transcript/audio were not archived. Today → Saved notes opens them; Undo notes change is available there."
        } catch { status = error.localizedDescription; saveNotesError = error.localizedDescription }
    }
    func accept(index: Int) {
        guard drafts.indices.contains(index), !accepted.contains(index), !active, !busy else { return }
        guard reviewedText == text else { status = "These notes changed after analysis. Review a fresh local prompt before adding a task."; return }
        let draft = drafts[index]
        let digest = LongMeetingReview.actionIdentity(draft)
        guard purpose != .meeting || confirmedCommitments.contains(digest) else { status = "Is this a next action you want to track? Confirm your commitment; a named speaker or proposed action does not establish ownership."; return }
        guard purpose != .meeting || projectSelections[digest] != nil || unassignedChoices.contains(digest) else { status = "Choose a project or explicitly keep this task unassigned. Keyword matches are suggestions only."; return }
        let chosenProject = projectSelections[digest]
        if let chosenProject {
            guard (try? WorkOrganizationStore.applicationStore().load().projects.contains { $0.id == chosenProject && !$0.archived }) == true else { status = "The chosen project changed or was archived. Choose an active project again."; reloadProjects(); return }
        }
        let provenance = purpose == .meeting ? "Meeting: "+title+"\n" : "From reviewed voice/task notes\n"
        let suggestion = LocalTaskSuggestion(title: draft.title, detail: provenance+draft.detail+"\nEvidence from reviewed notes: \""+draft.evidence+"\"", sourceLabel: purpose == .meeting ? "Local meeting notes · reviewed" : "Local voice task · reviewed", sourceKey: "meeting-notes:\(sessionID.uuidString):\(digest)", evidenceURL: nil, priority: taskPriorities[digest] ?? .normal)
        do {
            let result = try DailyTaskStore.applicationStore().addSuggestion(suggestion)
            if result.inserted, let chosenProject {
                do { _ = try WorkOrganizationStore.applicationStore().context(id: "task:"+result.task.id.uuidString, action: "Linked reviewed meeting task by you") { $0.projectID = chosenProject } }
                catch {
                    do { try DailyTaskStore.applicationStore().undoInsertion(result.task) }
                    catch { onTaskCaptured(result.task); onTasksChanged(); status = "Task was captured, but its project link could not be saved. Use Context or Undo capture in Today."; return }
                    throw error
                }
            }
            acceptedDrafts[digest] = result.task.id; refreshAcceptedRows()
            if result.inserted { onTaskCaptured(result.task) }
            onTasksChanged()
            status = result.inserted ? "Added to Today on this Mac. Undo capture is available in the main window." : "Already tracked in Today; the existing task was kept."
        }
        catch { status = error.localizedDescription }
    }
    func didUndo(_ task: DailyTask) {
        acceptedDrafts = acceptedDrafts.filter { $0.value != task.id }; refreshAcceptedRows()
    }
    func useQuestion() {
        guard !active, !busy, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let question = text.replacingOccurrences(of: #"(?m)^\[Microphone(?: · [^\]]+)?\]\s*"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        guard question.utf8.count <= LocalWorkAssistantChat.maximumQuestionBytes else { status = "Shorten the question to 2,000 UTF-8 bytes before using it in chat."; return }
        onQuestion?(question); panel?.orderOut(nil)
    }
}

struct MeetingAssistantView: View {
    @ObservedObject var model: MeetingAssistant
    @ObservedObject private var setup: LocalModelSetup
    @MeetingViewState private var speechExpanded: Bool
    @MeetingViewState private var summaryExpanded: Bool
    @MeetingViewState private var clearRequested = false
    @MeetingViewState private var editingOriginal: Bool
    init(model: MeetingAssistant) {
        self.model = model; self.setup = model.modelSetup
        _speechExpanded = .init(initialValue:model.speechBackend == .whisper && model.whisperFolder.isEmpty)
        _summaryExpanded = .init(initialValue:false)
        _editingOriginal = .init(initialValue:model.text.isEmpty)
    }
    var body: some View {
        ScrollViewReader { scroller in
        VStack(spacing:0) {
        MeetingCaptureHeader(model:model) { withAnimation { if model.compact { model.toggleCompact() }; speechExpanded = true; summaryExpanded = true; scroller.scrollTo("speech-settings",anchor:.top) } }
        HStack(alignment:.top,spacing:8) {
            if model.state == "Preparing" || model.state == "Stopping" || model.busy { ProgressView().controlSize(.small) }
            Text(model.status).font(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
            if model.busy && !model.active { Button("Cancel",action:model.cancelAnalysis).controlSize(.small) }
        }.padding(.horizontal,16).padding(.vertical,10)
        Divider()
        ScrollView {
        VStack(alignment: .leading, spacing: 12) {
            if !model.compact {
            if model.purpose == .meeting {
                Toggle("Participants know, and I am permitted to transcribe", isOn:$model.participantConsent).disabled(model.active)
                DisclosureGroup("Audio and running notes") {
                    Toggle("Include my microphone", isOn:$model.includeMicrophone).disabled(model.active)
                    Toggle("Generate running notes locally", isOn:$model.runningNotes).disabled(model.active || model.busy)
                    Text("Running notes use the selected local summary model. Stop to review before saving notes or tasks. No audio is saved.").font(.caption).foregroundStyle(.secondary)
                }.font(.callout)
            }
            Text(model.purpose == .meeting ? "Choose one meeting app. That app's other audio (including browser tabs) may also be included. Audio and transcript stay on this Mac; no video frames are read or saved. Speakers are labeled by input, not identified." : "Dictate using your microphone and the selected local speech engine. Nothing is sent automatically or saved as audio.").font(.callout).foregroundStyle(.secondary)
            DisclosureGroup("Speech and language settings",isExpanded:$speechExpanded) {
                VStack(alignment:.leading,spacing:8) {
                    Picker("Transcription engine",selection:$model.speechBackend) {
                        ForEach(MeetingAssistant.SpeechBackend.allCases,id: \.self) { Text($0.label).tag($0) }
                    }.disabled(model.active || model.busy)
                    if model.speechBackend == .whisper {
                        Picker("Spoken languages",selection:$model.whisperLanguage) {
                            ForEach(LocalWhisperLanguage.allCases,id: \.self) { Text($0.label).tag($0) }
                        }.disabled(model.active || model.busy)
                    Text("English + Hindi detects language first instead of forcing Hindi on English speech. It can compare a second local Hindi hypothesis for mixed speech, checking alignment and English wording outside the Hindi spans. Neither is guaranteed accurate; review the transcript. Summary language is separate. Your choice is remembered; stop capture before changing it.").font(.caption).foregroundStyle(.secondary)
                        Text(model.whisperFolder.isEmpty ? "No model selected" : URL(fileURLWithPath:model.whisperFolder).lastPathComponent).font(.callout).textSelection(.enabled)
                        HStack {
                            Button("Install model…") { model.modelSetupPresented = true }
                            Button("Choose local model…",action:model.chooseWhisperFolder)
                            Button("Check model",action:model.checkWhisperModel).disabled(model.whisperFolder.isEmpty)
                        }.disabled(model.active || model.busy)
                        if setup.installedSpeech != nil { Button("Use installed Whisper",action:model.useInstalledSpeech).disabled(model.active || model.busy) }
                        Text("Install downloads a verified free model only after you choose it. Custom local folders remain supported. English-only models are rejected; capture uses no paid service.").font(.caption).foregroundStyle(.secondary)
                        Link("Model files and setup guidance",destination:URL(string:"https://huggingface.co/argmaxinc/whisperkit-coreml")!).font(.caption)
                        Text("Model assets are not bundled. Select a trusted local export with a matching multilingual tokenizer. Mixed English/Hindi recognition is not yet accepted; correct names, language and wording before using the notes.").font(.caption).foregroundStyle(.secondary)
                        Text(model.speechSetupStatus).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    } else {
                        Button("Prepare Apple English speech assets",action:model.installSpeech).disabled(model.active || model.busy)
                        Text("Optional free proprietary engine. English only; choose Whisper for mixed English/Hindi.").font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            .id("speech-settings")
            DisclosureGroup("Summary and display settings",isExpanded:$summaryExpanded) {
                VStack(alignment:.leading,spacing:8) {
                    Picker("Summary language", selection: $model.summaryLanguage) {
                        ForEach(MeetingSummaryLanguage.allCases, id: \.self) { Text($0.label).tag($0) }
                    }.disabled(model.active || model.busy)
                    Toggle("Romanized transcript and evidence", isOn: $model.romanizedTranscript)
                    Text("Personal preferences saved on this Mac. English summaries can use Hindi speech. Romanization changes display only; original text and exact evidence stay intact.").font(.caption).foregroundStyle(.secondary)
                    Picker("Summarize with",selection:$model.summaryBackend) {
                        ForEach(MeetingAssistant.SummaryBackend.allCases,id: \.self) { Text($0.label).tag($0) }
                    }.disabled(model.active || model.busy || setup.busy)
                    if model.summaryBackend == .ollama {
                        Picker("Installed model",selection:Binding(get:{ model.summaryModel?.id ?? "" },set:model.chooseSummaryModel)) {
                            Text("Choose a local model…").tag("")
                            ForEach(model.summaryChoices) { Text($0.name+" · "+$0.digest.prefix(8)).tag($0.id) }
                        }.disabled(model.active || model.busy || setup.busy)
                        HStack { Button("Check installed models",action:setup.checkOllama); Button("Install a free model…") { model.modelSetupPresented = true } }.disabled(model.active || model.busy || setup.busy)
                        Text(setup.status).font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Only your selected transcript sections go to this local model. No tools, source accounts or automatic tasks. Switching a model clears its temporary AI results, retaining transcript and accepted work.").font(.caption).foregroundStyle(.secondary)
                }
            }.id("summary-settings")
            }
            if !model.audioInputs.isEmpty { Text("Audio delivery · current capture").font(.caption).fontWeight(.semibold) }
            ForEach(model.audioInputs) { input in
                VStack(alignment: .leading, spacing: 3) {
                    Text(input.source).font(.caption).fontWeight(.semibold)
                    Text(input.health?.description(live: model.state == "Listening") ?? "Input-level metrics are unavailable for the selected Apple engine.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !model.audioInputs.isEmpty { Text("Levels show audio delivery, not verified speech. Whisper publishes finalized windows after about 30 seconds plus processing; Stop also processes the shorter final tail.").font(.caption).foregroundStyle(.secondary) }
            HStack { Text(model.elapsedLabel).monospacedDigit(); Text(model.analysisCoverage).lineLimit(2) }.font(.caption).foregroundStyle(.secondary)
            ForEach(model.captureWarnings, id: \.self) { warning in Label(warning, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
            if !model.compact {
            if !model.meetingSummary.isEmpty {
                GroupBox("Meeting summary · verify against section notes") { Text(model.meetingSummary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                if !model.summaryIsCurrent { Text("The transcript changed or capture is ongoing. Reanalyze the final text or explicitly review a manual summary before saving.").font(.caption).foregroundStyle(.orange) }
            }
            if !model.active && !model.busy && !model.text.isEmpty {
                Toggle("Write or edit a manual reviewed summary", isOn: $model.manualSummaryMode)
                if model.manualSummaryMode {
                    TextEditor(text: $model.meetingSummary).frame(height: 100).border(.quaternary)
                    Toggle("I reviewed this summary against the current text", isOn: $model.manualSummaryReviewed)
                }
            }
            if !model.sectionSummaries.isEmpty {
                DisclosureGroup("AI section notes · review against transcript") {
                    ScrollView { Text(model.sectionSummaries.joined(separator: "\n\n")).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 130)
                }
            }
            if model.active {
                Text("Recent transcript · up to 8,000 characters shown; all \(model.text.utf8.count.formatted()) finalized bytes remain in temporary memory.").font(.caption).foregroundStyle(.secondary)
                ScrollView { Text(model.fullText.isEmpty ? "Waiting for speech…" : MeetingTranscriptDisplay.romanized(model.visibleTranscript,enabled:model.romanizedTranscript)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8) }.frame(minHeight: 140)
            } else {
                Text("Temporary transcript / your own notes · edit recognition errors before analysis").font(.caption)
                if model.romanizedTranscript && !editingOriginal && !model.text.isEmpty {
                    ScrollView { Text(MeetingTranscriptDisplay.romanized(model.text,enabled:true)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(8) }.frame(height:180).border(.quaternary)
                    HStack {
                        Text("Approximate Romanization, not an English translation. Original text is used for AI and quote checks.").font(.caption).foregroundStyle(.secondary)
                        Button("Edit original") { editingOriginal = true }.disabled(model.busy)
                    }
                } else {
                    TextEditor(text:$model.text).font(.body).frame(height:180).disabled(model.busy).border(.quaternary)
                        .overlay(alignment:.topLeading) { if model.text.isEmpty { Text("Start capture, or paste your own notes here.").font(.body).foregroundStyle(.tertiary).padding(8).allowsHitTesting(false) } }
                    if model.romanizedTranscript && !model.text.isEmpty { Button("Show romanized transcript") { editingOriginal = false }.font(.caption) }
                }
            }
            Text("Only tasks you add or notes you explicitly save persist. Close stops listening; Clear removes temporary text. Sleep and screen lock stop capture.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(model.summaryBackend == .ollama && model.summaryModel == nil ? "Set up local summaries…" : model.purpose == .task ? "Suggest tasks…" : "Summarize and suggest tasks…") {
                    if model.summaryBackend == .ollama && model.summaryModel == nil { withAnimation { summaryExpanded = true; scroller.scrollTo("summary-settings",anchor:.top) } }
                    else { model.prepareReview() }
                }.disabled(model.active || model.busy || model.text.isEmpty)
                if model.purpose == .question { Button("Use as question", action: model.useQuestion).disabled(model.active || model.busy || model.text.isEmpty) }
                if model.purpose == .meeting { Button("Review & save notes…", action: model.prepareSaveNotes).disabled(model.active || model.busy || model.meetingSummary.isEmpty) }
                if model.busy { ProgressView().controlSize(.small); Button("Cancel", action: model.cancelAnalysis) }
                Spacer(); Button("Clear temporary text") { clearRequested = true }.disabled(model.active || model.busy || model.text.isEmpty)
            }
            if !model.drafts.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(Array(model.drafts.enumerated()).dropFirst(model.proposalPage*20).prefix(20)), id: \.offset) { index, draft in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack { Text(draft.title).fontWeight(.semibold); Spacer(); Button(model.accepted.contains(index) ? "Added" : "Add to Today") { model.accept(index: index) }.disabled(model.accepted.contains(index) || model.active || model.busy || (model.purpose == .meeting && !model.confirmedCommitments.contains(LongMeetingReview.actionIdentity(draft)))) }
                                Text(draft.detail).font(.callout)
                                Text("Evidence: “"+MeetingTranscriptDisplay.romanized(draft.evidence,enabled:model.romanizedTranscript)+"”").font(.caption).foregroundStyle(.secondary)
                                if model.romanizedTranscript { DisclosureGroup("Original evidence") { Text(draft.evidence).font(.caption).textSelection(.enabled) } }
                                Picker("Your task priority", selection: Binding(get: { model.taskPriorities[LongMeetingReview.actionIdentity(draft)] ?? .normal }, set: { model.taskPriorities[LongMeetingReview.actionIdentity(draft)] = $0 })) {
                                    ForEach([DailyTaskPriority.routine, .normal, .high, .urgent], id: \.self) { Text($0.displayLabel ?? "Normal").tag($0) }
                                }.disabled(model.active || model.busy || model.accepted.contains(index))
                                Text("Ownership and urgency are not verified by transcription. Add only what you intend to track; no deadline is assigned.").font(.caption).foregroundStyle(.secondary)
                                if model.purpose == .meeting {
                                    Toggle("I want to track this as my commitment", isOn: Binding(get: { model.confirmedCommitments.contains(LongMeetingReview.actionIdentity(draft)) }, set: { chosen in
                                        let key = LongMeetingReview.actionIdentity(draft)
                                        if chosen { model.confirmedCommitments.insert(key) } else { model.confirmedCommitments.remove(key) }
                                    })).toggleStyle(.checkbox).disabled(model.active || model.busy || model.accepted.contains(index))
                                    let matches = model.choices(for: draft)
                                    Text(matches.isEmpty ? "Which project should this belong to? Choose one or keep it unassigned." : (matches.count > 1 ? "Several project keywords match. Choose the right project." : "Suggested project from your keyword. Review or change it; Add to Today confirms the choice.")).font(.caption).foregroundStyle(.secondary)
                                    ForEach(matches) { match in Text(match.name+" · "+match.reason).font(.caption).foregroundStyle(.secondary) }
                                    Picker("Project", selection: Binding<String>(get: {
                                        let key = LongMeetingReview.actionIdentity(draft)
                                        return model.projectSelections[key]?.uuidString ?? (model.unassignedChoices.contains(key) ? "unassigned" : "choose")
                                    }, set: { value in
                                        if value == "choose" { let key = LongMeetingReview.actionIdentity(draft); model.projectSelections[key] = nil; model.unassignedChoices.remove(key) }
                                        else { model.chooseProject(UUID(uuidString: value), draft: draft) }
                                    })) {
                                        Text("Choose project…").tag("choose")
                                        Text("Keep unassigned").tag("unassigned")
                                        ForEach(model.projects) { Text($0.name).tag($0.id.uuidString) }
                                    }.disabled(model.active || model.busy || model.accepted.contains(index))
                                }
                            }.padding(10).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }.frame(minHeight: 140, maxHeight: 260)
                HStack {
                    Text("\(model.drafts.count) evidence-linked proposals · page \(model.proposalPage+1) of \(max(1,(model.drafts.count+19)/20))").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Previous") { model.proposalPage -= 1 }.disabled(model.proposalPage == 0)
                    Button("Next") { model.proposalPage += 1 }.disabled((model.proposalPage+1)*20 >= model.drafts.count)
                }
            }
            }
        }.padding(20)
        }
        }.frame(minWidth:model.minimumContentSize.width,minHeight:model.minimumContentSize.height)
        .confirmationDialog("Clear this temporary transcript?", isPresented:$clearRequested) {
            Button("Clear temporary text",role:.destructive,action:model.clear)
            Button("Keep notes",role:.cancel) { }
        } message: { Text("Copy or save reviewed notes first. Accepted tasks and saved notes stay intact.") }
        .onChange(of: model.text) { _, _ in model.manualSummaryReviewed = false; model.summaryIsCurrent = false }
        .onChange(of:model.state) { _, state in if ["Paused","Stopped"].contains(state) && model.romanizedTranscript && !model.text.isEmpty { editingOriginal = false } }
        .onChange(of: model.meetingSummary) { _, _ in model.manualSummaryReviewed = false }
        .sheet(isPresented:$model.modelSetupPresented) {
            VStack(alignment:.leading,spacing:16) {
                Text("Install free local models").font(.title2)
                ScrollView { LocalModelInstallationView(setup:setup) }
                HStack { if setup.installedSpeech != nil { Button("Use installed Whisper") { model.useInstalledSpeech(); model.modelSetupPresented = false } }; Spacer(); Button("Done") { model.modelSetupPresented = false } }
            }.padding(22).frame(width:560,height:570)
        }
        .sheet(isPresented: $model.previewPresented) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Review exact local AI input").font(.title2)
                Text("Each displayed section is processed separately by the selected local model. No tools or provider writes. Suggestions must quote the supplied text.").foregroundStyle(.secondary)
                ScrollView { Text(model.preview).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                HStack { Button("Cancel") { model.previewPresented = false }; Spacer(); Button("Analyze on this Mac", action: model.analyze).buttonStyle(.borderedProminent) }
            }.padding(22).frame(width: 560, height: 500)
        }
        .sheet(isPresented: $model.saveNotesPresented) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Save reviewed meeting notes").font(.title2)
                Text("Stores this summary, section notes, coverage warnings and accepted-task links only in Work Hub's owner-only local storage. Raw transcript and audio are excluded. Existing saved notes for this session will be updated.").font(.callout).foregroundStyle(.secondary)
                if let error = model.saveNotesError { Text(error).font(.callout).foregroundStyle(.red) }
                if let note = model.notesToSave {
                    ScrollView { VStack(alignment: .leading, spacing: 12) {
                        Text(note.title).font(.headline)
                        Text(note.processingCoverage).font(.caption).foregroundStyle(.secondary)
                        ForEach(note.captureWarnings, id: \.self) { Text($0).foregroundStyle(.orange).font(.caption) }
                        Text(note.summary).textSelection(.enabled)
                        DisclosureGroup("Section notes included in this save") { Text(note.sectionNotes.joined(separator: "\n\n")).font(.caption).textSelection(.enabled) }
                    }.frame(maxWidth: .infinity, alignment: .leading) }
                }
                HStack { Button("Cancel") { model.saveNotesPresented = false }; Spacer(); Button("Save reviewed notes", action: model.saveNotes).buttonStyle(.borderedProminent) }
            }.padding(24).frame(width: 560, height: 500)
        }
        }
    }
}
