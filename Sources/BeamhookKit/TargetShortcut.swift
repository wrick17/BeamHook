import Foundation

public struct TargetShortcut: Codable, Hashable, Sendable {
    public let keyCode: UInt16
    public let modifiers: UInt64
    public let keyLabel: String

    // NSEvent.ModifierFlags and CGEventFlags share these documented raw bit
    // positions. Keeping the persisted value raw leaves BeamhookKit independent
    // of AppKit while the app target handles display formatting.
    private static let control = UInt64(1 << 18)
    private static let option = UInt64(1 << 19)
    private static let shift = UInt64(1 << 17)
    private static let command = UInt64(1 << 20)
    private static let modifierMask = control | option | shift | command
    private static let requiredMask = control | option | command

    public init(keyCode: UInt16, modifiers: UInt64, keyLabel: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers & Self.modifierMask
        self.keyLabel = keyLabel
    }

    public var hasRequiredModifier: Bool { modifiers & Self.requiredMask != 0 }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.keyCode == rhs.keyCode && lhs.modifiers == rhs.modifiers
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(keyCode)
        hasher.combine(modifiers)
    }
}

public enum TargetShortcutAssignment: Equatable {
    case saved
    case duplicate(existingTargetID: String)
    case invalidModifiers
}

public final class TargetShortcutStore {
    private let defaults: UserDefaults
    private let key = "targetShortcuts"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> [String: TargetShortcut] {
        guard let data = defaults.data(forKey: key),
              let stored = try? JSONDecoder().decode([String: TargetShortcut].self, from: data)
        else { return [:] }
        return stored.filter { $0.value.hasRequiredModifier }
    }

    @discardableResult
    public func assign(_ shortcut: TargetShortcut, to targetID: String) -> TargetShortcutAssignment {
        guard shortcut.hasRequiredModifier else { return .invalidModifiers }
        var shortcuts = load()
        if let duplicate = shortcuts.first(where: {
            $0.key != targetID && $0.value == shortcut
        }) {
            return .duplicate(existingTargetID: duplicate.key)
        }
        shortcuts[targetID] = shortcut
        save(shortcuts)
        return .saved
    }

    public func remove(targetID: String) {
        var shortcuts = load()
        shortcuts.removeValue(forKey: targetID)
        save(shortcuts)
    }

    private func save(_ shortcuts: [String: TargetShortcut]) {
        guard let data = try? JSONEncoder().encode(shortcuts) else { return }
        defaults.set(data, forKey: key)
    }
}
