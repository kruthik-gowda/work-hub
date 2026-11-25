import Foundation
import CryptoKit

public struct SpeechModelFile: Sendable {
    public let path: String
    public let url: URL
    public let bytes: Int64
    public let sha256: String
    public init(path: String, url: URL, bytes: Int64, sha256: String) { self.path = path; self.url = url; self.bytes = bytes; self.sha256 = sha256 }
}
public struct SpeechModelManifest: Sendable {
    public static let maximumFileBytes: Int64 = 1_500_000_000
    public let id: String
    public let files: [SpeechModelFile]
    public var bytes: Int64 { files.reduce(0) { $0+$1.bytes } }
    public init(id: String, files: [SpeechModelFile]) throws {
        guard !id.isEmpty, id.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }), (1...100).contains(files.count), Set(files.map(\.path)).count == files.count else { throw LocalModelError.invalid }
        for file in files {
            guard !file.path.hasPrefix("/"), !file.path.contains("\\"), file.path.utf8.count <= 400,
                  file.path.split(separator:"/",omittingEmptySubsequences:false).allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  !file.path.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains),
                  file.url.scheme == "https", file.url.host == "huggingface.co", file.url.user == nil, file.url.password == nil,
                  file.url.query == nil, file.url.fragment == nil, file.url.port == nil || file.url.port == 443, (1...Self.maximumFileBytes).contains(file.bytes), file.sha256.count == 64,
                  file.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw LocalModelError.invalid }
        }
        guard files.reduce(Int64(0),{ $0+$1.bytes }) <= 2_000_000_000 else { throw LocalModelError.invalid }
        self.id = id; self.files = files
    }
}
public actor LocalSpeechModelInstaller {
    public typealias Fetch = @Sendable (SpeechModelFile, @escaping @Sendable (Int64) -> Void) async throws -> URL
    private let root: URL
    private var installing = false
    public init(root: URL) { self.root = root }
    public static var applicationRoot: URL { FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("WorkHub/Models",isDirectory:true) }
    public static func hash(_ url: URL, bytes: Int64) throws -> String {
        let values = try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, values.fileSize == Int(bytes) else { throw LocalModelError.integrity }
        let input = try FileHandle(forReadingFrom:url); defer { try? input.close() }
        var digest = SHA256(), count: Int64 = 0
        while let data = try input.read(upToCount:1_048_576), !data.isEmpty {
            try Task.checkCancellation(); count += Int64(data.count); guard count <= bytes else { throw LocalModelError.integrity }; digest.update(data:data)
        }
        guard count == bytes else { throw LocalModelError.integrity }
        return digest.finalize().map { String(format:"%02x",$0) }.joined()
    }
    private func verify(_ folder: URL, manifest: SpeechModelManifest) throws {
        guard try folder.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey]).isSymbolicLink != true else { throw LocalModelError.integrity }
        for file in manifest.files {
            let url = folder.appendingPathComponent(file.path)
            guard url.resolvingSymlinksInPath().path.hasPrefix(folder.resolvingSymlinksInPath().path+"/"), try Self.hash(url,bytes:file.bytes) == file.sha256 else { throw LocalModelError.integrity }
        }
        _ = try LocalWhisperAssets(folder:folder)
    }
    public func install(manifest: SpeechModelManifest, fetch: Fetch = PublicModelDownload.fetch,
                        requireOnline: @escaping @Sendable () throws -> Void = NetworkAccessPolicy.requireOnline,
                        progress: @escaping @Sendable (Int64,Int64) -> Void = { _,_ in }) async throws -> URL {
        guard !installing else { throw LocalModelError.busy }; installing = true; defer { installing = false }
        let manager = FileManager.default
        try manager.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        guard try root.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey]).isSymbolicLink != true else { throw LocalModelError.integrity }
        guard let lock = try WorkHubInstanceLock.acquire(at:root.appendingPathComponent(".model-install.lock")) else { throw LocalModelError.busy }
        defer { withExtendedLifetime(lock) {} }
        // Only our exact manifest ID is inspected. Corrupt previous versions stay
        // untouched; publication always creates a fresh immutable directory.
        let previous = try manager.contentsOfDirectory(at:root,includingPropertiesForKeys:nil).filter { $0.lastPathComponent.hasPrefix(manifest.id+"-") }.prefix(20)
        for folder in previous {
            if (try? verify(folder,manifest:manifest)) != nil { progress(manifest.bytes,manifest.bytes); return try LocalWhisperAssets(folder:folder).folder }
            try Task.checkCancellation()
        }
        try requireOnline()
        let stage = root.appendingPathComponent(".install-"+UUID().uuidString,isDirectory:true)
        try manager.createDirectory(at:stage,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? manager.removeItem(at:stage) }
        var completed: Int64 = 0
        for file in manifest.files {
            try Task.checkCancellation(); try requireOnline()
            let before = completed
            let temp = try await fetch(file) { written in progress(before+min(file.bytes,max(0,written)),manifest.bytes) }
            defer { try? manager.removeItem(at:temp) }
            guard try Self.hash(temp,bytes:file.bytes) == file.sha256 else { throw LocalModelError.integrity }
            let target = stage.appendingPathComponent(file.path)
            try manager.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try manager.moveItem(at:temp,to:target); try manager.setAttributes([.posixPermissions:0o600],ofItemAtPath:target.path)
            completed += file.bytes; progress(completed,manifest.bytes)
        }
        try Task.checkCancellation(); try requireOnline(); try verify(stage,manifest:manifest)
        let receipt = try JSONSerialization.data(withJSONObject:["manifest":manifest.id,"bytes":manifest.bytes,"license":"MIT model/export; tokenizer vendor notices accompany Work Hub","source":"https://huggingface.co/argmaxinc/whisperkit-coreml"])
        let licenseURL = stage.appendingPathComponent("LICENSE.txt")
        try Data(SpeechModelManifest.whisperLicenseNotice.utf8).write(to:licenseURL); try manager.setAttributes([.posixPermissions:0o600],ofItemAtPath:licenseURL.path)
        let receiptURL = stage.appendingPathComponent("workhub-model-receipt.json")
        try receipt.write(to:receiptURL,options:.atomic); try manager.setAttributes([.posixPermissions:0o600],ofItemAtPath:receiptURL.path)
        let destination = root.appendingPathComponent(manifest.id+"-"+UUID().uuidString,isDirectory:true)
        try manager.moveItem(at:stage,to:destination)
        return try LocalWhisperAssets(folder:destination).folder
    }
}

/// Unauthenticated public assets only. Download-to-file avoids a model-sized RAM
/// buffer. Exact length/hash are required again before atomic publication.
public final class PublicModelDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let file: SpeechModelFile
    private let progress: @Sendable (Int64) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL,Error>?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var cancelled = false
    private var error: Error?
    private var result: URL?
    private var redirects = 0
    private init(file: SpeechModelFile, progress: @escaping @Sendable (Int64) -> Void) { self.file = file; self.progress = progress }
    public static func redirectAllowed(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, let host = url.host?.lowercased(), url.port == nil || url.port == 443 else { return false }
        return host == "huggingface.co" || host.hasSuffix(".huggingface.co") || host.hasSuffix(".hf.co")
    }
    public static func fetch(_ file: SpeechModelFile, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        try NetworkAccessPolicy.requireOnline(); try Task.checkCancellation()
        guard file.url.host == "huggingface.co", redirectAllowed(file.url), (1...SpeechModelManifest.maximumFileBytes).contains(file.bytes) else { throw LocalModelError.invalid }
        let download = PublicModelDownload(file:file,progress:progress)
        return try await withTaskCancellationHandler { try await withCheckedThrowingContinuation { download.start($0) } } onCancel: { download.cancel(CancellationError()) }
    }
    public func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition,URLCredential?) -> Void) {
        completionHandler(challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust ? .performDefaultHandling : .cancelAuthenticationChallenge,nil)
    }
    private func start(_ continuation: CheckedContinuation<URL,Error>) {
        lock.lock(); defer { lock.unlock() }
        guard !cancelled else { continuation.resume(throwing:CancellationError()); return }
        self.continuation = continuation
        let config = LocalModelHTTP.configuration(); config.timeoutIntervalForRequest = 60; config.timeoutIntervalForResource = 1800
        let session = URLSession(configuration:config,delegate:self,delegateQueue:nil); self.session = session
        var request = URLRequest(url:file.url); request.httpShouldHandleCookies = false; request.cachePolicy = .reloadIgnoringLocalCacheData
        task = session.downloadTask(with:request); task?.resume()
    }
    private func cancel(_ reason: Error) { lock.lock(); cancelled = true; error = reason; let task = task; lock.unlock(); task?.cancel() }
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        lock.lock(); redirects += 1; let allowed = redirects <= 5; lock.unlock()
        guard !NetworkAccessPolicy.isOfflineOnly else { cancel(NetworkAccessError.offlineOnly); completionHandler(nil); return }
        guard allowed, let url = request.url, Self.redirectAllowed(url) else { cancel(LocalModelError.integrity); completionHandler(nil); return }
        var safe = request; safe.setValue(nil,forHTTPHeaderField:"Authorization"); safe.setValue(nil,forHTTPHeaderField:"Cookie"); safe.setValue(nil,forHTTPHeaderField:"Proxy-Authorization"); completionHandler(safe)
    }
    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard !NetworkAccessPolicy.isOfflineOnly else { cancel(NetworkAccessError.offlineOnly); return }
        guard totalBytesWritten <= file.bytes, totalBytesExpectedToWrite <= file.bytes else { cancel(LocalModelError.integrity); return }
        progress(totalBytesWritten)
    }
    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let response = downloadTask.response as? HTTPURLResponse, response.statusCode == 200, let url = response.url, Self.redirectAllowed(url) else { cancel(LocalModelError.integrity); return }
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("workhub-model-download-"+UUID().uuidString)
        do { try FileManager.default.moveItem(at:location,to:destination); lock.lock(); result = destination; lock.unlock() }
        catch { cancel(error) }
    }
    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError taskError: Error?) {
        lock.lock(); let continuation = continuation; self.continuation = nil; let file = result; let failure = error ?? taskError; self.session = nil; self.task = nil; lock.unlock()
        session.invalidateAndCancel()
        if let failure { if let file { try? FileManager.default.removeItem(at:file) }; continuation?.resume(throwing:failure) }
        else if let file { continuation?.resume(returning:file) }
        else { continuation?.resume(throwing:LocalModelError.integrity) }
    }
}
