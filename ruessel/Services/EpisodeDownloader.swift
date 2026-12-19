import Foundation
import Observation
import SwiftData

/// Location and housekeeping of downloaded episode audio files.
nonisolated enum EpisodeFiles {
    /// `Application Support/Podcasts`, excluded from backups (files can always be re-downloaded).
    static var directory: URL {
        let base = URL.applicationSupportDirectory.appending(path: "Podcasts", directoryHint: .isDirectory)
        if !FileManager.default.fileExists(atPath: base.path(percentEncoded: false)) {
            try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            var url = base
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
        return base
    }

    static func url(for fileName: String) -> URL {
        directory.appending(path: fileName)
    }

    static func remove(_ fileName: String?) {
        guard let fileName else { return }
        try? FileManager.default.removeItem(at: url(for: fileName))
    }

    /// File name for an episode's audio, keeping the original extension so AVPlayer
    /// recognizes the format.
    static func fileName(key: String, audioURL: URL, mimeType: String?) -> String {
        var ext = audioURL.pathExtension.lowercased()
        if ext.isEmpty || ext.count > 4 {
            switch mimeType?.lowercased() {
            case "audio/mp4", "audio/x-m4a", "audio/m4a": ext = "m4a"
            case "audio/aac": ext = "aac"
            case "audio/ogg", "audio/opus": ext = "ogg"
            default: ext = "mp3"
            }
        }
        return "\(key).\(ext)"
    }
}

/// Downloads podcast episodes on request and tracks their progress.
@Observable
final class EpisodeDownloader {
    /// Download progress (0…1) per episode key, only for running downloads.
    private(set) var progress: [String: Double] = [:]
    /// Last error message per episode key.
    private(set) var errors: [String: String] = [:]

    @ObservationIgnored private var tasks: [String: URLSessionDownloadTask] = [:]
    @ObservationIgnored private var episodes: [String: Episode] = [:]
    @ObservationIgnored private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForResource = 60 * 60 * 2
        return URLSession(configuration: configuration, delegate: SessionDelegate(owner: self), delegateQueue: nil)
    }()

    func isDownloading(_ episode: Episode) -> Bool {
        progress[episode.key] != nil
    }

    func download(_ episode: Episode) {
        let key = episode.key
        guard tasks[key] == nil, !episode.isDownloaded,
              let url = URL(string: episode.audioURL) else { return }
        var request = URLRequest(url: url)
        request.setValue("Ruessel/1.0 (Podcast)", forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: request)
        task.taskDescription = EpisodeFiles.fileName(key: key, audioURL: url, mimeType: episode.audioType)
        tasks[key] = task
        episodes[key] = episode
        errors[key] = nil
        progress[key] = 0
        task.resume()
    }

    func cancel(_ key: String) {
        tasks[key]?.cancel()
        finish(key)
    }

    /// Removes the downloaded file but keeps the episode (and its position).
    func deleteDownload(_ episode: Episode) {
        cancel(episode.key)
        EpisodeFiles.remove(episode.localFileName)
        episode.localFileName = nil
        try? episode.modelContext?.save()
    }

    private func finish(_ key: String) {
        tasks[key] = nil
        episodes[key] = nil
        progress[key] = nil
    }

    // MARK: Delegate callbacks (main actor)

    fileprivate func didProgress(_ fileName: String, fraction: Double) {
        guard let key = key(for: fileName), progress[key] != nil else { return }
        progress[key] = fraction
    }

    fileprivate func didComplete(_ fileName: String, error: String?) {
        guard let key = key(for: fileName) else { return }
        let episode = episodes[key]
        finish(key)
        if let error {
            errors[key] = error
        } else if let episode {
            episode.localFileName = fileName
            try? episode.modelContext?.save()
        }
    }

    private func key(for fileName: String) -> String? {
        let key = (fileName as NSString).deletingPathExtension
        return tasks[key] != nil ? key : nil
    }
}

/// URLSession delegate; moves finished files into place and reports back on the main actor.
private nonisolated final class SessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    weak var owner: EpisodeDownloader?

    init(owner: EpisodeDownloader) {
        self.owner = owner
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let fileName = downloadTask.taskDescription, totalBytesExpectedToWrite > 0 else { return }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        Task { @MainActor [weak owner] in owner?.didProgress(fileName, fraction: fraction) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let fileName = downloadTask.taskDescription else { return }
        var error: String?
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            error = FeedFetchError.http(http.statusCode).localizedDescription
        } else {
            // The temporary file is deleted when this method returns, so move it now.
            let destination = EpisodeFiles.url(for: fileName)
            do {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: location, to: destination)
            } catch let moveError {
                error = moveError.localizedDescription
            }
        }
        let message = error
        Task { @MainActor [weak owner] in owner?.didComplete(fileName, error: message) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let error, let fileName = task.taskDescription else { return }
        if (error as? URLError)?.code == .cancelled { return }
        let message = error.localizedDescription
        Task { @MainActor [weak owner] in owner?.didComplete(fileName, error: message) }
    }
}
