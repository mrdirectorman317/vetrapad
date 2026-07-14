//  ProfileModel.swift
//
//  ┌───────────────────────────────────────────────────────────────────┐
//  │  SHARED FILE. Keep byte-identical between vetrapad and              │
//  │  VetraProcesses (same rule as PacketProtocol.swift).               │
//  │  The Mac owns/edits these profiles and ships them to the iPad; both │
//  │  ends decode the same JSON, so the model has to match exactly.      │
//  └───────────────────────────────────────────────────────────────────┘

import Foundation

/// What a button does when tapped. The iPad only ever sends a
/// `SHORTCUT_TRIGGER(buttonId)`; the Mac looks the id up in the active
/// profile and runs the matching `BarButton.action`.
public enum BarAction: Codable, Equatable {
    /// Synthesize a keystroke, e.g. "cmd+shift+r", "i", "space".
    case shortcut(keys: String)
    /// Fire a Keyboard Maestro macro by name (Mac shells out to KM).
    case keyboardMaestro(macro: String)
    /// No-op placeholder (useful while laying out a strip).
    case none

    private enum CodingKeys: String, CodingKey { case action, keys, macro }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .action) {
        case "shortcut":
            self = .shortcut(keys: try c.decode(String.self, forKey: .keys))
        case "keyboardMaestro":
            self = .keyboardMaestro(macro: try c.decode(String.self, forKey: .macro))
        default:
            self = .none
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .shortcut(keys):
            try c.encode("shortcut", forKey: .action)
            try c.encode(keys, forKey: .keys)
        case let .keyboardMaestro(macro):
            try c.encode("keyboardMaestro", forKey: .action)
            try c.encode(macro, forKey: .macro)
        case .none:
            try c.encode("none", forKey: .action)
        }
    }
}

/// One button in a top/bottom bar.
///
/// The action's fields (`action`/`keys`/`macro`) are encoded *flat*, at the
/// same level as `id`/`label`, so a button reads as one tidy JSON object:
///   `{ "id": 1, "label": "Copy", "action": "shortcut", "keys": "cmd+c" }`
public struct BarButton: Codable, Equatable, Identifiable {
    /// Stable id sent in `SHORTCUT_TRIGGER`. Unique within a profile.
    public var id: UInt16
    public var label: String
    /// Optional SF Symbol name shown above/instead of the label.
    public var systemImage: String?
    public var action: BarAction

    public init(id: UInt16, label: String, systemImage: String? = nil, action: BarAction) {
        self.id = id
        self.label = label
        self.systemImage = systemImage
        self.action = action
    }

    private enum CodingKeys: String, CodingKey { case id, label, systemImage }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UInt16.self, forKey: .id)
        label = try c.decode(String.self, forKey: .label)
        systemImage = try c.decodeIfPresent(String.self, forKey: .systemImage)
        // Pull action/keys/macro from the *same* container level.
        action = try BarAction(from: decoder)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(label, forKey: .label)
        try c.encodeIfPresent(systemImage, forKey: .systemImage)
        try action.encode(to: encoder)   // writes action/keys/macro at this level
    }
}

/// The button layout for one macOS app, keyed by bundle id in the store.
public struct AppProfile: Codable, Equatable {
    public var topBar: [BarButton]
    public var bottomBar: [BarButton]

    public init(topBar: [BarButton] = [], bottomBar: [BarButton] = []) {
        self.topBar = topBar
        self.bottomBar = bottomBar
    }

    public static let empty = AppProfile()
}

/// Full profile set: bundleId → layout, plus a fallback used when the
/// frontmost app has no dedicated profile.
public struct ProfileSet: Codable, Equatable {
    public var byBundleId: [String: AppProfile]
    public var fallback: AppProfile

    public init(byBundleId: [String: AppProfile] = [:], fallback: AppProfile = .empty) {
        self.byBundleId = byBundleId
        self.fallback = fallback
    }

    public func profile(for bundleId: String?) -> AppProfile {
        guard let bundleId, let match = byBundleId[bundleId] else { return fallback }
        return match
    }
}
