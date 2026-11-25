import AppKit
import SwiftUI
import WorkHubCore

@MainActor
final class LocalModelSetup: ObservableObject {
    static let shared = LocalModelSetup()
    let isolated: Bool
    private let installer: LocalSpeechModelInstaller
    @Published var busy = false
    @Published var status = "Choose an installation explicitly. No work data, credentials or audio is sent."
    @Published var fraction: Double?
    @Published var installedSpeech: URL?
    @Published var largerSpeechModel = false
    @Published var models: [LocalOllamaMeetingModel] = []
    private var operation: Task<Void,Never>?
    private var generation = UUID()
    init(isolated: Bool = false, root: URL = LocalSpeechModelInstaller.applicationRoot) {
        self.isolated = isolated; installer = .init(root:root)
        if isolated { status = "Synthetic fixture · model downloads, discovery and app launch are disabled." }
    }
    func cancel() { guard !isolated, busy else { return }; generation = UUID(); operation?.cancel(); status = "Cancelling… previously installed models are kept. Ollama may retain its resumable download cache." }
    func toggleBilingualDetector() {
        guard !isolated, !busy else { return }
        do { let enabled = !LocalMLXLanguageDetector.isConfigured; try LocalMLXLanguageDetector.setEnabled(enabled); status = enabled ? "Enhanced local English/Hindi speech enabled for the next capture. No audio is playing or recording." : "Enhanced speech disabled for the next capture. Its local runtime, models, notes and selected speech model were retained." }
        catch { status = "Local bilingual configuration could not be changed. Existing notes, models and connections were retained." }
    }
    func installSpeech() {
        guard !isolated, !busy else { return }; busy = true; fraction = 0
        let expected = UUID(); generation = expected
        let manifest: SpeechModelManifest = largerSpeechModel ? .multilingualTurboFull : .multilingualTurbo
        status = "Downloading and verifying Whisper · \(largerSpeechModel ? "1.64 GB" : "649 MB") · public model files only…"
        operation = Task { [weak self] in
            guard let self else { return }; defer { self.busy = false; self.fraction = nil }
            do {
                let folder = try await self.installer.install(manifest:manifest,progress:{ [weak self] done,total in
                    Task { @MainActor in guard let self, self.generation == expected, self.busy else { return }; self.fraction = Double(done)/Double(max(1,total)) }
                })
                guard !Task.isCancelled else { throw CancellationError() }
                self.installedSpeech = folder
                self.status = "Whisper installed and verified on this Mac. Use it in Meeting Notes, then Check model. Downloading does not start listening or change your selected model. Review English/Hindi wording against the audio; a larger model is not proof of accuracy."
            } catch { self.status = Task.isCancelled || error is CancellationError ? "Download cancelled. Previous installations and your notes are unchanged." : error.localizedDescription }
        }
    }
    func checkOllama() {
        guard !isolated, !busy else { return }; busy = true; generation = UUID(); fraction = nil; status = "Checking local Ollama models…"
        operation = Task { [weak self] in
            guard let self else { return }; defer { self.busy = false }
            do { let loaded = try await LocalOllamaMeetingModel.list(); try Task.checkCancellation(); self.models = loaded; self.status = self.models.isEmpty ? "Ollama is running with no verified local models. Install a free model in Settings → Local models." : "\(self.models.count) installed local model(s). Choose one in your current workflow. Cloud/remote models are excluded." }
            catch { if Task.isCancelled { self.status = "Model check cancelled. Previously listed models need a fresh check before use." } else { self.models = []; self.status = LocalModelError.unavailable.localizedDescription } }
        }
    }
    func installOllama(_ choice: OllamaInstallChoice) {
        guard !isolated, !busy else { return }; busy = true; fraction = nil
        let expected = UUID(); generation = expected
        status = "Installing \(choice.rawValue) through local Ollama. Only the model name is sent; public weights need internet."
        operation = Task { [weak self] in
            guard let self else { return }; defer { self.busy = false; self.fraction = nil }
            do {
                let model = try await OllamaModelInstallation.pull(choice) { [weak self] update in
                    Task { @MainActor in guard let self, self.generation == expected, self.busy else { return }; self.fraction = update.total > 0 ? Double(update.completed)/Double(update.total) : nil }
                }
                try Task.checkCancellation()
                self.models = self.models.filter { $0.name != model.name }+[model]
                self.status = "Installed \(model.name) locally. Select it for meeting summaries; no transcript was sent by installation."
            } catch { self.status = Task.isCancelled || error is CancellationError ? "Model download cancelled. Ollama may retain resumable layers; existing models stay installed." : error.localizedDescription }
        }
    }
    func openOllama() {
        guard !isolated else { return }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.electron.ollama") else { status = "Install the free Ollama Mac app using the official download link, open it once, then Check Ollama. Work Hub does not install privileged helpers."; return }
        status = "Opening Ollama… then choose Check Ollama."
        NSWorkspace.shared.openApplication(at:url,configuration:.init()) { [weak self] _,error in
            let message = error == nil ? "Ollama opened. Choose Check Ollama to verify the local service and models." : "macOS could not open Ollama. Open the official app manually, then Check Ollama. Work Hub does not change system trust or management settings."
            Task { @MainActor in self?.status = message }
        }
    }
}
struct LocalModelInstallationView: View {
    @ObservedObject var setup: LocalModelSetup
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Speech recognition").font(.headline)
            Text("Whisper Turbo · MIT · English/Hindi. Speech recognition stays on this Mac, separate from English summaries.").font(.callout)
            Picker("Speech model", selection: $setup.largerSpeechModel) {
                Text("Compact · 649 MB download").tag(false)
                Text("Larger · 1.64 GB download").tag(true)
            }.disabled(setup.busy || setup.isolated)
            Text("The larger export is a comparison option with higher memory use. Install keeps the current model and your notes intact; select the new folder explicitly after checking it.").font(.caption).foregroundStyle(.secondary)
            if !setup.isolated {
                Text(LocalMLXLanguageDetector.isConfigured ? "Enhanced English/Hindi speech is configured locally. It combines MLX for Hindi-dominant windows with Core ML for English-dominant windows. MLX weights are about 3 GB; runtime and Core ML use more memory. Audio stays in memory; no network requests are made." : "Enhanced bilingual speech is not configured. Built-in language detection can miss Hindi in code-switched meetings; review mixed speech carefully.").font(.caption).foregroundStyle(.secondary)
                if LocalMLXLanguageDetector.isConfigured || FileManager.default.fileExists(atPath:LocalMLXLanguageDetector.disabledConfigurationURL.path) {
                    Button(LocalMLXLanguageDetector.isConfigured ? "Use Core ML speech instead" : "Enable enhanced English/Hindi speech",action:setup.toggleBilingualDetector).disabled(setup.busy)
                }
            }
            Button("Install free Whisper model",action:setup.installSpeech).disabled(setup.busy || setup.isolated)
            Divider()
            Text("Meeting summaries").font(.headline)
            Text("Install and open the free Ollama Mac app first. 4B is the lighter starting option while development tools are busy; 9B uses more memory. Both Qwen models use Apache-2.0. Download sizes vary by runtime variant.").font(.callout)
            HStack { Link("Get Ollama for Mac",destination:URL(string:"https://ollama.com/download/mac")!); Button("Open Ollama",action:setup.openOllama); Button("Check Ollama",action:setup.checkOllama) }.disabled(setup.isolated || setup.busy)
            ForEach(OllamaInstallChoice.allCases,id: \.self) { choice in Button("Install "+choice.label) { setup.installOllama(choice) }.disabled(setup.isolated || setup.busy) }
            Text("Downloads contact public model providers only after Install. No work context or account key is included. Installed models are retained if an operation fails; cancelling Ollama stops Work Hub's request, but the runtime may finish/cache a layer.").font(.caption).foregroundStyle(.secondary)
            if setup.busy { HStack { if let fraction = setup.fraction { ProgressView(value:fraction).frame(maxWidth:220) } else { ProgressView().controlSize(.small) }; Button("Cancel",action:setup.cancel) } }
            Text(setup.status).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
}
