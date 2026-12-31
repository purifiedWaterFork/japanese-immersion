import Foundation
import Observation
import UIKit

/// Speech models are downloaded or imported, never bundled with the app.
@MainActor @Observable
final class ModelStore {
    static let defaultAddress = "https://huggingface.co/NeemaShioSe/Whisper-Anime-ggml/resolve/main/whisper-ja-anime-v0.3.bin"

    private(set) var models: [URL] = []
    private(set) var progress: Double?
    var error: String?
    var selectedName = UserDefaults.standard.string(forKey: "immersion.model") ?? "" {
        didSet { UserDefaults.standard.set(selectedName, forKey: "immersion.model") }
    }
    var selected: URL? { models.first { $0.lastPathComponent == selectedName } ?? models.first }

    @ObservationIgnored private var task: URLSessionDownloadTask?
    @ObservationIgnored private var observation: NSKeyValueObservation?

    static var directory: URL { URL.applicationSupportDirectory.appending(path: "Models", directoryHint: .isDirectory) }

    init() { refresh() }

    func refresh() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: nil)) ?? []
        models = files.filter { $0.pathExtension == "bin" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func download(_ address: String) {
        guard task == nil else { return }
        guard let url = URL(string: address), url.scheme == "https", url.pathExtension == "bin" else {
            error = "Enter an https address that ends in .bin."
            return
        }
        error = nil
        progress = 0
        UIApplication.shared.isIdleTimerDisabled = true
        let name = url.lastPathComponent
        let download = URLSession.shared.downloadTask(with: url) { @Sendable [weak self] temporary, response, failure in
            // The temporary file disappears when this closure returns, so move it here.
            var message: String?
            if let temporary, (response as? HTTPURLResponse)?.statusCode == 200 {
                do { try ModelStore.install(temporary, named: name, moving: true) }
                catch { message = error.localizedDescription }
            } else {
                message = failure?.localizedDescription ?? "The model download failed."
            }
            let outcome = message
            Task { @MainActor in self?.finished(name, message: outcome) }
        }
        observation = download.progress.observe(\.fractionCompleted) { @Sendable [weak self] value, _ in
            let fraction = value.fractionCompleted
            Task { @MainActor in if self?.task != nil { self?.progress = fraction } }
        }
        task = download
        download.resume()
    }

    func cancel() { task?.cancel() }

    private func finished(_ name: String, message: String?) {
        task = nil
        observation = nil
        progress = nil
        error = message
        UIApplication.shared.isIdleTimerDisabled = false
        refresh()
        if message == nil { selectedName = name }
    }

    nonisolated static func install(_ source: URL, named name: String, moving: Bool) throws {
        var directory = URL.applicationSupportDirectory.appending(path: "Models", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
        let handle = try FileHandle(forReadingFrom: source)
        let magic = try handle.read(upToCount: 4)
        try handle.close()
        // ggml files start with "ggml" stored little-endian.
        guard magic == Data("lmgg".utf8) else { throw CocoaError(.fileReadCorruptFile) }
        let destination = directory.appending(path: name)
        try? FileManager.default.removeItem(at: destination)
        if moving { try FileManager.default.moveItem(at: source, to: destination) }
        else { try FileManager.default.copyItem(at: source, to: destination) }
    }

    func importFile(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            try Self.install(url, named: url.lastPathComponent, moving: false)
            error = nil
            refresh()
            selectedName = url.lastPathComponent
        } catch {
            self.error = "That file isn’t a ggml speech model."
        }
    }

    func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        refresh()
    }
}
