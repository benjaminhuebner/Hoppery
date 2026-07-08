//
//  BrewError.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.07.26.
//

import Foundation

public enum BrewError: Error, LocalizedError, Sendable, Equatable {
    case managerNotInstalled(SourceKind)
    case noSourceAvailable(String)
    /// - `message`: what the user reads.
    /// - `detail`: the tool's own line when Hoppery didn't recognize it (expert mode: `technicalDescription`).
    case commandFailed(command: String, exitCode: Int32, message: String, detail: String? = nil)
    case launchFailed(String, String)
    case timedOut(String)
    case userCancelled
    case passwordRequired
    case network(String)
    case verificationFailed(String)
    case unsupported(String)
    case notFound(String)
    /// The manager is installed but refuses to run until this is resolved.
    case blocked(BackendBlocker)

    /// What the user reads: "Couldn’t …" and the next step, without commands, paths or codes.
    /// `technicalDescription` keeps those for expert mode.
    public var errorDescription: String? {
        switch self {
        case .managerNotInstalled(let kind):
            "Couldn’t continue because \(kind.displayName) isn’t installed."
        case .noSourceAvailable(let name):
            "Couldn’t install \(name) because no source that offers it is turned on."
        case .commandFailed(_, _, let message, _):
            message
        case .launchFailed:
            "Couldn’t start a program Hoppery needs. Try again."
        case .timedOut:
            "Couldn’t finish because it took too long. Try again."
        case .userCancelled:
            "Cancelled."
        case .passwordRequired:
            "Couldn’t continue without your password. Try again while Hoppery is open."
        case .network(let message):
            message
        case .verificationFailed(let message):
            message
        case .unsupported(let message):
            message
        case .notFound(let what):
            "Couldn’t find \(what). Try again later."
        case .blocked(.xcodeLicense):
            "Couldn’t continue because Xcode’s license agreement isn’t accepted on this Mac yet."
        }
    }

    /// Full technical detail, shown in expert mode (the operation's output and the console).
    public var technicalDescription: String {
        switch self {
        case .commandFailed(let command, let code, let message, let detail):
            "\(command) exited with \(code): \(detail ?? message)"
        case .launchFailed(let command, let reason):
            "Couldn’t run \(command): \(reason)"
        case .timedOut(let command):
            "\(command) took too long and was stopped."
        default:
            errorDescription ?? String(describing: self)
        }
    }
}

extension Error {
    /// A short, human message for any error.
    public var brewMessage: String {
        if let brew = self as? BrewError { return brew.errorDescription ?? "Couldn’t finish. Try again." }
        if self is CancellationError { return "Cancelled." }
        if let url = self as? URLError {
            switch url.code {
            case .notConnectedToInternet: return "You’re offline."
            case .timedOut: return "The server took too long to respond."
            case .cannotFindHost, .cannotConnectToHost: return "The server couldn’t be reached."
            default: return url.localizedDescription
            }
        }
        return (self as NSError).localizedDescription
    }

    public var isCancellation: Bool {
        self is CancellationError || (self as? BrewError) == .userCancelled
            || (self as? URLError)?.code == .cancelled
    }
}
