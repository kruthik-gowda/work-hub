import AppKit
import AVFoundation
@preconcurrency import ScreenCaptureKit
import WorkHubCore

/// A deliberately separate diagnostic utility: no accounts, model, network, microphone,
/// transcript access or changes to the running Work Hub. It never starts at launch.
private final class SampleSink: @unchecked Sendable {
    struct Snapshot { let seconds: Double; let peak: Float; let error: Bool }
    private let lock = NSLock()
    private let writer: LocalAudioSampleFile
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?
    private var closed = false
    private var failed = false
    private var peak: Float = 0
    init(directory: URL) throws { writer = try LocalAudioSampleFile(directory: directory) }
    var snapshot: Snapshot { lock.withLock { .init(seconds: writer.seconds, peak: peak, error: failed) } }
    func append(_ sample: CMSampleBuffer) {
        lock.withLock {
            guard !closed, !failed, writer.frames < LocalAudioSampleFile.maximumFrames else { return }
            let frames = CMSampleBufferGetNumSamples(sample)
            guard frames > 0 else { return }
            guard let description = CMSampleBufferGetFormatDescription(sample),
                  let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description),
                  let source = AVAudioFormat(streamDescription: basic),
                  source.sampleRate.isFinite, (8_000...192_000).contains(source.sampleRate),
                  (1...8).contains(source.channelCount), Double(frames) / source.sampleRate <= 5,
                  let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(frames)) else { failed = true; return }
            input.frameLength = input.frameCapacity
            guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(input.frameLength), into: input.mutableAudioBufferList) == noErr else { failed = true; return }
            if source != inputFormat { converter = AVAudioConverter(from: source, to: format); inputFormat = source }
            guard let converter, let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(frames) * 16_000 / source.sampleRate + 256)) else { failed = true; return }
            var supplied = false
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, state in
                if supplied { state.pointee = .noDataNow; return nil }
                supplied = true; state.pointee = .haveData; return input
            }
            guard status != .error, error == nil else { failed = true; return }
            write(output)
        }
    }
    private func write(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0, let channel = buffer.floatChannelData?[0] else { return }
        let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        do { _ = try writer.append(samples) } catch { failed = true }
    }
    func finish() throws -> URL? {
        try lock.withLock {
            if !closed, !failed, writer.frames < LocalAudioSampleFile.maximumFrames, let converter {
                // Flush only the resampler's bounded tail, without adding silence.
                for _ in 0..<3 {
                    guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 256) else { break }
                    var error: NSError?
                    let status = converter.convert(to: output, error: &error) { _, state in state.pointee = .endOfStream; return nil }
                    if status == .error || error != nil { failed = true; break }
                    write(output)
                    if status == .endOfStream || output.frameLength == 0 { break }
                }
            }
            closed = true
            return try writer.finish()
        }
    }
}

@available(macOS 14.0, *)
@MainActor
private final class SampleRecorder: NSObject, NSApplicationDelegate, NSWindowDelegate, SCStreamOutput, SCStreamDelegate, SCContentSharingPickerObserver {
    private var window: NSWindow!
    private var consent: NSButton!
    private var start: NSButton!
    private var stop: NSButton!
    private var reveal: NSButton!
    private var status: NSTextField!
    private var progress: NSProgressIndicator!
    private var stream: SCStream?
    private nonisolated let queue = DispatchQueue(label: "workhub.sample.audio")
    private nonisolated let sinkHolder = SinkHolder()
    private var sink: SampleSink?
    private var timer: Timer?
    private var selectedAt: Date?
    private var selecting = false
    private var finishing = false
    private var generation = UUID()
    private var savedURL: URL?
    private let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/WorkHub/AudioSamples", isDirectory: true)

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let appItem = NSMenuItem(); let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Audio Sample", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu; menu.addItem(appItem); NSApp.mainMenu = menu
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 510, height: 560), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Work Hub Audio Sample"; window.delegate = self
        let title = NSTextField(labelWithString: "Keep a private audio sample")
        title.font = .systemFont(ofSize: 21, weight: .semibold)
        let description = NSTextField(wrappingLabelWithString: "Capture 5–10 minutes from one meeting app to investigate transcription quality. Stop after five minutes, or let it stop automatically at ten. Nothing is transcribed or uploaded.")
        let privacy = NSTextField(wrappingLabelWithString: "App audio only · Microphone off · No video\nSaved as a private WAV on this Mac until you delete it. Your existing Work Hub and temporary notes stay open.")
        privacy.textColor = .secondaryLabelColor
        consent = NSButton(checkboxWithTitle: "Participants agree to keeping this audio sample", target: self, action: #selector(consentChanged))
        consent.setAccessibilityLabel("Participants agree to keeping this audio sample")
        start = NSButton(title: "Choose meeting app…", target: self, action: #selector(choose))
        start.bezelStyle = .rounded; start.isEnabled = false
        stop = NSButton(title: "Stop and keep sample", target: self, action: #selector(stopClicked))
        stop.bezelStyle = .rounded; stop.isEnabled = false
        progress = NSProgressIndicator(); progress.style = .bar; progress.isIndeterminate = false; progress.minValue = 0; progress.maxValue = Double(LocalAudioSampleFile.maximumSeconds)
        status = NSTextField(wrappingLabelWithString: "Ready. Nothing is recording.")
        status.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        status.setAccessibilityLabel("Audio sample status")
        reveal = NSButton(title: "Show saved sample in Finder", target: self, action: #selector(showSample))
        reveal.bezelStyle = .rounded; reveal.isEnabled = false
        let location = NSTextField(wrappingLabelWithString: "Location: ~/Library/Application Support/WorkHub/AudioSamples\nNo automatic cleanup. Review before sharing; meeting audio may be sensitive.")
        location.font = .systemFont(ofSize: 11); location.textColor = .secondaryLabelColor
        let actions = NSStackView(views: [start, stop]); actions.orientation = .horizontal; actions.spacing = 8
        let stack = NSStackView(views: [title, description, privacy, consent, actions, progress, status, reveal, location])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        window.contentView!.addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 24), stack.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor, constant: -24), stack.topAnchor.constraint(equalTo: window.contentView!.topAnchor, constant: 24), stack.bottomAnchor.constraint(lessThanOrEqualTo: window.contentView!.bottomAnchor, constant: -24), progress.widthAnchor.constraint(equalTo: stack.widthAnchor)])
        for label in [description, privacy, status!, location] { label.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        window.center(); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    @objc private func consentChanged() { start.isEnabled = consent.state == .on && stream == nil && !selecting && !finishing }
    @objc private func choose() {
        guard consent.state == .on, stream == nil, !selecting, !finishing else { return }
        generation = UUID(); savedURL = nil; reveal.isEnabled = false
        progress.doubleValue = 0; status.stringValue = "Choose only the app playing the meeting. Capture starts after Share."
        start.isEnabled = false; consent.isEnabled = false; stop.isEnabled = true; selecting = true
        let picker = SCContentSharingPicker.shared
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = [.singleApplication]
        configuration.excludedBundleIDs = ["com.local.workhub.audio-sample", "com.local.workhub"]
        configuration.allowsChangingSelectedContent = false
        picker.defaultConfiguration = configuration; picker.add(self); picker.isActive = true
        picker.present(using: .application)
    }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor [weak self] in await self?.begin(filter) }
    }
    private func begin(_ filter: SCContentFilter) async {
        guard selecting else { return }; selecting = false
        let expected = generation
        do {
            let sink = try SampleSink(directory: directory)
            self.sink = sink; sinkHolder.set(sink)
            let configuration = SCStreamConfiguration()
            configuration.capturesAudio = true; configuration.excludesCurrentProcessAudio = true
            if #available(macOS 15.0, *) { configuration.captureMicrophone = false }
            configuration.sampleRate = 48_000; configuration.channelCount = 1
            configuration.width = 2; configuration.height = 2
            configuration.minimumFrameInterval = CMTime(seconds: 1, preferredTimescale: 1)
            // No microphone and no screen output are ever registered.
            let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            self.stream = stream
            status.stringValue = "Starting selected-app audio…"
            try await stream.startCapture()
            guard generation == expected, !finishing else { try? await stream.stopCapture(); return }
            selectedAt = .now
            status.stringValue = "Recording selected app · 00:00 / 10:00\nMicrophone off. Stops automatically."
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        } catch { await finish(message: "Capture could not start. Check macOS app-audio sharing, then try again.") }
    }
    private func tick() {
        guard let snapshot = sink?.snapshot else { return }
        progress.doubleValue = snapshot.seconds
        let level = snapshot.peak > 0 ? String(format: "%.0f dBFS", 20 * log10(Double(snapshot.peak))) : "digital silence"
        status.stringValue = "Recording selected app · "+duration(snapshot.seconds)+" / 10:00\nInput: "+level+" · Microphone off"
        if snapshot.error { Task { await finish(message: "An audio segment could not be saved. The sample may be incomplete.") } }
        else if snapshot.seconds >= Double(LocalAudioSampleFile.maximumSeconds) { Task { await finish(message: "10-minute limit reached.") } }
        else if let selectedAt, Date.now.timeIntervalSince(selectedAt) > Double(LocalAudioSampleFile.maximumSeconds + 30) { Task { await finish(message: "10½-minute waiting limit reached. Review audio delivery.") } }
        else if snapshot.seconds == 0 { status.stringValue += "\nWaiting for app audio. Make sure the selected app is playing sound." }
    }
    @objc private func stopClicked() { Task { await finish(message: "Stopped by you.") } }
    private func finish(message: String) async {
        guard !finishing else { return }; finishing = true; generation = UUID()
        selecting = false; timer?.invalidate(); timer = nil
        stop.isEnabled = false; start.isEnabled = false
        SCContentSharingPicker.shared.remove(self); SCContentSharingPicker.shared.isActive = false
        let stream = self.stream; self.stream = nil
        if let stream { try? await stream.stopCapture() }
        // Barrier drains received audio before closing the WAV, including final callbacks.
        await withCheckedContinuation { continuation in queue.async { continuation.resume() } }
        sinkHolder.set(nil)
        do {
            savedURL = try sink?.finish()
            let seconds = sink?.snapshot.seconds ?? 0
            progress.doubleValue = seconds
            if let savedURL {
                status.stringValue = message+"\nKept "+duration(seconds)+" locally.\n"+savedURL.lastPathComponent
                reveal.isEnabled = true
            } else { status.stringValue = message+"\nNo audio received; no sample was kept." }
        } catch { status.stringValue = "Could not finalize the sample. Check the local AudioSamples folder before trying again." }
        sink = nil; selectedAt = nil; finishing = false
        consent.state = .off; consent.isEnabled = true; start.isEnabled = false
    }
    @objc private func showSample() { if let savedURL { NSWorkspace.shared.activateFileViewerSelecting([savedURL]) } }
    private func duration(_ seconds: Double) -> String { String(format: "%02d:%02d", Int(seconds) / 60, Int(seconds) % 60) }
    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) { if type == .audio { sinkHolder.append(sampleBuffer) } }
    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) { Task { @MainActor [weak self] in guard let self, self.stream != nil else { return }; await self.finish(message: "macOS stopped sharing. The retained sample may be partial.") } }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) { Task { @MainActor [weak self] in await self?.finish(message: "Selection canceled.") } }
    nonisolated func contentSharingPickerStartDidFailWithError(_ error: any Error) { Task { @MainActor [weak self] in await self?.finish(message: "The macOS picker could not open. No audio was started.") } }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard stream != nil || selecting || finishing else { return .terminateNow }
        Task { if finishing { while finishing { try? await Task.sleep(for: .milliseconds(50)) } } else { await finish(message: "Recorder closed.") }; sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

private final class SinkHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var sink: SampleSink?
    func set(_ sink: SampleSink?) { lock.withLock { self.sink = sink } }
    func append(_ buffer: CMSampleBuffer) { lock.withLock { sink }?.append(buffer) }
}

if CommandLine.arguments == [CommandLine.arguments[0], "--self-check"] {
    // Reads only invented PCM in a temporary folder; never opens an audio device or GUI.
    let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("workhub-wav-playability-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    do {
        let writer = try LocalAudioSampleFile(directory: directory)
        _ = try writer.append((0..<16_000).map { Float(sin(Double($0) * 0.03) * 0.25) })
        guard let url = try writer.finish() else { throw LocalAudioSampleFile.Failure.unavailable }
        let reader = try AVAudioFile(forReading: url)
        print("Synthetic WAV: \(reader.length) frames, \(reader.processingFormat.sampleRate) Hz, \(reader.processingFormat.channelCount) channel(s), \(reader.processingFormat.commonFormat.rawValue) sample format")
        guard reader.length == 16_000, reader.processingFormat.sampleRate == 16_000, reader.processingFormat.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: reader.processingFormat, frameCapacity: 16_000) else { throw LocalAudioSampleFile.Failure.invalidAudio }
        var decoded = 0
        for _ in 0..<8 {
            try reader.read(into: buffer, frameCount: AVAudioFrameCount(16_000 - decoded))
            guard let samples = buffer.floatChannelData?[0] else { throw LocalAudioSampleFile.Failure.invalidAudio }
            for index in 0..<Int(buffer.frameLength) {
                guard abs(samples[index] - Float(sin(Double(decoded + index) * 0.03) * 0.25)) < 0.00001 else { throw LocalAudioSampleFile.Failure.invalidAudio }
            }
            decoded += Int(buffer.frameLength)
            if decoded == 16_000 || buffer.frameLength == 0 { break }
        }
        print("Synthetic decoded frames: \(decoded); file bytes: \((try Data(contentsOf: url)).count)")
        guard decoded == 16_000 else { throw LocalAudioSampleFile.Failure.invalidAudio }
        print("PASS: private Float32 WAV decodes with AVAudioFile; duration and PCM preserved. No device, account or GUI opened.")
    } catch { print("FAIL: synthetic sample file check: \(error)"); exit(1) }
} else {
    let application = NSApplication.shared
    let delegate = SampleRecorder()
    application.setActivationPolicy(.regular)
    application.delegate = delegate
    application.run()
}
