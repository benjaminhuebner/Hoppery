//
//  Downloader.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 26.08.26.
//

import BrewCore
import Foundation
import Synchronization

/// Downloads files with byte progress, cancellation and HTTP status checking.
enum Downloader {
    /// Downloads `url` to `destination` (replacing it). `progress` receives (bytes written, expected bytes).
    static func download(
        from url: URL,
        to destination: URL,
        progress: @escaping @Sendable (Int64, Int64?) -> Void = { _, _ in }
    ) async throws {
        var request = URLRequest(url: url)
        request.setValue(UserAgent.hoppery, forHTTPHeaderField: "User-Agent")
        let delegate = DownloadDelegate(destination: destination, progress: progress)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: request)

        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    delegate.setContinuation(continuation)
                    task.resume()
                }
            } onCancel: {
                task.cancel()
            }
        } catch let error as URLError {
            throw failure(error)
        }
    }

    /// Fetches a small resource into memory (JSON, checksum lists).
    static func data(from url: URL, accept: String? = nil) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue(UserAgent.hoppery, forHTTPHeaderField: "User-Agent")
        if let accept { request.setValue(accept, forHTTPHeaderField: "Accept") }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError {
            throw failure(error)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw httpError(http, url: url)
        }
        return data
    }

    private static func failure(_ error: URLError) -> any Error {
        if error.code == .cancelled { return CancellationError() }
        return BrewError.network(String(localized: "Couldn’t download it. \(error.brewMessage)", bundle: #bundle))
    }

    static func httpError(_ response: HTTPURLResponse, url: URL) -> BrewError {
        if (response.statusCode == 403 || response.statusCode == 429), url.host() == "api.github.com" {
            return .network(String(localized: "Couldn’t reach GitHub right now. Try again in a few minutes.",
                                   bundle: #bundle))
        }
        // The status code and URL go to the console, not into the user-facing message.
        CommandJournal.note("\(url.absoluteString) answered HTTP \(response.statusCode).")
        if response.statusCode == 404 {
            return .notFound(String(localized: "the download", bundle: #bundle))
        }
        return .network(String(localized: "Couldn’t download it because the server isn’t answering. Try again later.",
                               bundle: #bundle))
    }

    /// Throws `BrewError.verificationFailed` unless the file's SHA-256 equals `expected` (hex, any case).
    static func verify(_ file: URL, sha256 expected: String, name: String) throws {
        let actual = try FileDigest.sha256Hex(of: file)
        guard actual == expected.lowercased() else {
            CommandJournal.note("\(name): SHA-256 \(actual.prefix(12))… doesn’t match \(expected.lowercased().prefix(12))….")
            throw BrewError.verificationFailed(String(localized: "Couldn’t verify the download. Try again.",
                                                      bundle: #bundle))
        }
    }

    /// A fresh private temporary directory. The caller removes it.
    static func makeTemporaryDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "Hoppery-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        return dir
    }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, Sendable {
    private struct State {
        var continuation: CheckedContinuation<Void, Error>?
        var failure: Error?
        var finished = false
    }

    private let destination: URL
    private let progress: @Sendable (Int64, Int64?) -> Void
    private let state = Mutex(State())

    init(destination: URL, progress: @escaping @Sendable (Int64, Int64?) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    func setContinuation(_ continuation: CheckedContinuation<Void, Error>) {
        state.withLock { $0.continuation = continuation }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        progress(totalBytesWritten, totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode),
           let url = downloadTask.originalRequest?.url {
            state.withLock { $0.failure = Downloader.httpError(http, url: url) }
            return
        }
        // The temporary file disappears when this method returns, so move it now.
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            try fm.moveItem(at: location, to: destination)
        } catch {
            state.withLock { $0.failure = error }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (continuation, failure): (CheckedContinuation<Void, Error>?, Error?) = state.withLock { s in
            guard !s.finished else { return (nil, nil) }
            s.finished = true
            let c = s.continuation
            s.continuation = nil
            return (c, error ?? s.failure)
        }
        if let failure {
            continuation?.resume(throwing: failure)
        } else {
            continuation?.resume()
        }
    }
}

/// Throttles progress reports so a fast download doesn't flood the operation log.
final class ProgressThrottle: Sendable {
    private let last = Mutex<Double>(-1)
    private let minimumStep = 0.005

    /// Returns true when `value` moved far enough since the last accepted value.
    func accept(_ value: Double) -> Bool {
        last.withLock { previous in
            guard value >= 1 || value - previous >= minimumStep || value < previous else { return false }
            previous = value
            return true
        }
    }
}
