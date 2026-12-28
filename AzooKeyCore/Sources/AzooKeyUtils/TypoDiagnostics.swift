import Foundation

public enum TypoModel: String, CaseIterable, Sendable {
    case small
    case xsmall
}

/// Speed and memory figures of typo repair, shared between the keyboard and the app.
/// Only numbers and the chosen model's name are stored, never anything that was typed.
@MainActor
public enum TypoDiagnostics {
    public struct Timing: Equatable, Sendable {
        public var lastMilliseconds: Int
        public var slowestMilliseconds: Int
        public var count: Int
    }

    public struct Memory: Equatable, Sendable {
        /// Bytes used by the keyboard process when it was last measured.
        public var footprint: Int
        /// The largest footprint seen since the figures were last reset.
        public var peak: Int

        public init(footprint: Int, peak: Int) {
            self.footprint = footprint
            self.peak = peak
        }
    }

    static let modelKey = "naokey.typo.model"
    static let memoryKey = "naokey.typo.memory"
    static func timingKey(_ model: TypoModel) -> String {
        "naokey.typo.timing.\(model.rawValue)"
    }

    /// Replaced by tests.
    public static var defaults: UserDefaults = SharedStore.userDefaults

    public static var selectedModel: TypoModel {
        get {
            defaults.string(forKey: modelKey).flatMap(TypoModel.init(rawValue:)) ?? .small
        }
        set {
            defaults.set(newValue.rawValue, forKey: modelKey)
        }
    }

    public static func timing(for model: TypoModel) -> Timing? {
        guard let values = defaults.array(forKey: timingKey(model)) as? [Int], values.count == 3 else {
            return nil
        }
        return Timing(lastMilliseconds: values[0], slowestMilliseconds: values[1], count: values[2])
    }

    public static var memory: Memory? {
        guard let values = defaults.array(forKey: memoryKey) as? [Int], values.count == 2 else {
            return nil
        }
        return Memory(footprint: values[0], peak: values[1])
    }

    public static func record(duration: Duration, model: TypoModel, memory measured: Memory?) {
        let components = duration.components
        let milliseconds = Int(components.seconds * 1000 + components.attoseconds / 1_000_000_000_000_000)
        let previous = timing(for: model)
        defaults.set(
            [milliseconds, max(milliseconds, previous?.slowestMilliseconds ?? 0), (previous?.count ?? 0) + 1],
            forKey: timingKey(model)
        )
        record(memory: measured)
    }

    public static func record(memory measured: Memory?) {
        guard let measured else {
            return
        }
        defaults.set([measured.footprint, max(measured.peak, memory?.peak ?? 0)], forKey: memoryKey)
    }

    public static func reset() {
        for model in TypoModel.allCases {
            defaults.removeObject(forKey: timingKey(model))
        }
        defaults.removeObject(forKey: memoryKey)
    }
}
