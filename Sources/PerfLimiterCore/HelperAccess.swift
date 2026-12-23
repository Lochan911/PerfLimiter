// HelperAccess.swift — what the helper allows right now, and what to tell the person about it.
// Monitoring and the app's own settings never need the helper. Each control that does says so itself.
import Foundation

public enum HelperAccess: String, Sendable, CaseIterable {
    case notInstalled        // never installed, or removed
    case silent              // installed, but it does not answer
    case unreadable          // it answers, but in a form this app does not know
    case updateAvailable     // it works; the app brings a newer one
    case ready

    /// - unreadable: how often in a row a helper that is alive sent a status this app could not read
    public static func now(installed: Bool, answering: Bool, unreadable: Int, current: Bool) -> HelperAccess {
        if !installed { return .notInstalled }
        if unreadable >= 2 { return .unreadable }
        if !answering { return .silent }
        return current ? .ready : .updateAvailable
    }
    /// Whether controls that need the helper can be used.
    public var controls: Bool { self == .ready || self == .updateAvailable }
    /// Only an update of a working helper can wait. The others are the reason why controls are off.
    public var canWait: Bool { self == .updateAvailable }

    public var title: String {
        switch self {
        case .notInstalled: return "Limits need the helper"
        case .silent: return "The helper doesn’t answer"
        case .unreadable: return "This helper doesn’t fit this app"
        case .updateAvailable: return "Helper update available"
        case .ready: return "The helper is running"
        }
    }
    public var reason: String {
        switch self {
        case .notInstalled: return "Readings, history and the app’s own settings work without it. Controls that need it are switched off below."
        case .silent: return "It is installed but isn’t running. Controls that need it are switched off until it answers. Reinstalling it usually helps."
        case .unreadable: return "It runs, but this app can’t read its answers. That happens when app and helper come from versions far apart. Nothing is sent to it until you update."
        case .updateAvailable: return "The installed helper keeps working. You can update later."
        case .ready: return ""
        }
    }
}
