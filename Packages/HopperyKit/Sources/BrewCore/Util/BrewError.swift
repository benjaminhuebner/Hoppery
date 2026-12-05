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
            String(localized: "Couldn’t continue because \(kind.displayName) isn’t installed.", bundle: #bundle,
                   comment: "%@ is Homebrew or zerobrew.")
        case .noSourceAvailable(let name):
            String(localized: "Couldn’t install \(name) because no source that offers it is turned on.",
                   bundle: #bundle, comment: "%@ is an app’s name.")
        case .commandFailed(_, _, let message, _):
            message
        case .launchFailed:
            String(localized: "Couldn’t start a program Hoppery needs. Try again.", bundle: #bundle)
        case .timedOut:
            String(localized: "Couldn’t finish because it took too long. Try again.", bundle: #bundle)
        case .userCancelled:
            Self.cancelled
        case .passwordRequired:
            String(localized: "Couldn’t continue without your password. Try again while Hoppery is open.",
                   bundle: #bundle)
        case .network(let message):
            message
        case .verificationFailed(let message):
            message
        case .unsupported(let message):
            message
        case .notFound(let what):
            String(localized: "Couldn’t find \(what). Try again later.", bundle: #bundle,
                   comment: "%@ is a noun phrase such as “Hoppery’s helper” or “the download”.")
        case .blocked(.xcodeLicense):
            String(localized: "Couldn’t continue because Xcode’s license agreement isn’t accepted on this Mac yet.",
                   bundle: #bundle)
        }
    }

    static var cancelled: String {
        String(localized: "Cancelled.", bundle: #bundle, comment: "An install, update or removal was stopped.")
    }

    /// Full technical detail, shown in expert mode (the operation's output and the console).
    public var technicalDescription: String {
        switch self {
        case .commandFailed(let command, let code, let message, let detail):
            String(localized: "\(command) exited with code \(code): \(detail ?? message)", bundle: #bundle,
                   comment: "Expert mode. 1: a command line or program, 2: its exit status, 3: its error.")
        case .launchFailed(let command, let reason):
            String(localized: "Couldn’t run \(command): \(reason)", bundle: #bundle,
                   comment: "Expert mode. 1: a command line, 2: macOS’s reason.")
        case .timedOut(let command):
            String(localized: "\(command) took too long and was stopped.", bundle: #bundle,
                   comment: "Expert mode. %@ is a command line or “Hoppery’s helper”.")
        default:
            errorDescription ?? String(describing: self)
        }
    }
}

extension Error {
    /// A short, human message for any error.
    public var brewMessage: String {
        if let brew = self as? BrewError {
            return brew.errorDescription ?? String(localized: "Couldn’t finish. Try again.", bundle: #bundle)
        }
        if self is CancellationError { return BrewError.cancelled }
        if let url = self as? URLError {
            switch url.code {
            case .notConnectedToInternet: return String(localized: "You’re offline.", bundle: #bundle)
            case .timedOut: return String(localized: "The server took too long to respond.", bundle: #bundle)
            case .cannotFindHost, .cannotConnectToHost:
                return String(localized: "The server couldn’t be reached.", bundle: #bundle)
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
