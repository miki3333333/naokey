import Foundation

/// Finds the App Group that the app and the keyboard can really use.
///
/// Tools that sign the app with a free Apple ID may rename the App Group, typically by appending the team ID.
/// The identifier written in the source is therefore only the last candidate.
public enum AppGroup {
    public static let declaredIdentifier = "group.io.github.miki3333333.naokey"

    public static let identifier: String = choose(
        candidates: infoPlistGroups() + provisioningProfileGroups(),
        isAvailable: { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) != nil }
    )

    /// Shared container of the App Group. Falls back to the process's own storage when no group is usable,
    /// so that a badly signed build still types instead of crashing.
    public static var containerURL: URL {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) {
            return url
        }
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let fallback = library.appendingPathComponent("SharedContainerFallback", isDirectory: true)
        try? FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
        return fallback
    }

    static func choose(candidates: [String], isAvailable: (String) -> Bool) -> String {
        let all = candidates + [declaredIdentifier]
        // Prefer a group derived from ours over unrelated ones that a signing profile may also carry.
        let ordered = all.filter { $0.hasPrefix(declaredIdentifier) } + all.filter { !$0.hasPrefix(declaredIdentifier) }
        return ordered.first(where: isAvailable) ?? declaredIdentifier
    }

    /// AltStore and SideStore record the groups they registered in `ALTAppGroups`.
    private static func infoPlistGroups() -> [String] {
        Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
    }

    private static func provisioningProfileGroups() -> [String] {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else {
            return []
        }
        return groups(fromProvisioningProfile: data)
    }

    /// A provisioning profile is a signed container with a plain XML property list inside it.
    static func groups(fromProvisioningProfile data: Data) -> [String] {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound ..< data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound ..< end.upperBound], options: PropertyListSerialization.ReadOptions(), format: nil),
              let entitlements = (plist as? [String: Any])?["Entitlements"] as? [String: Any] else {
            return []
        }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }
}
