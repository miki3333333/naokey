@testable import AzooKeyUtils
import XCTest

final class AppGroupTests: XCTestCase {
    private let declared = AppGroup.declaredIdentifier

    func test_usesTheDeclaredGroupWhenItIsAvailable() {
        XCTAssertEqual(AppGroup.choose(candidates: [], isAvailable: { _ in true }), declared)
    }

    func test_followsAGroupRenamedByTheSigningTool() {
        let renamed = declared + ".ABCDE12345"
        XCTAssertEqual(AppGroup.choose(candidates: ["group.other", renamed], isAvailable: { $0 != declared }), renamed)
    }

    func test_keepsTheDeclaredNameWhenNoGroupIsUsable() {
        XCTAssertEqual(AppGroup.choose(candidates: ["group.other"], isAvailable: { _ in false }), declared)
    }

    func test_readsGroupsFromAProvisioningProfile() {
        let profile = """
        binary-signature<?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict><key>Entitlements</key><dict>
        <key>com.apple.security.application-groups</key><array><string>group.a.TEAM</string></array>
        </dict></dict></plist>trailing-bytes
        """
        XCTAssertEqual(AppGroup.groups(fromProvisioningProfile: Data(profile.utf8)), ["group.a.TEAM"])
        XCTAssertEqual(AppGroup.groups(fromProvisioningProfile: Data("nothing".utf8)), [])
    }
}

@MainActor
final class TypoDiagnosticsTests: XCTestCase {
    private func useEmptyDefaults() -> UserDefaults {
        let name = "TypoDiagnosticsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        let previous = TypoDiagnostics.defaults
        TypoDiagnostics.defaults = defaults
        addTeardownBlock { @MainActor in
            TypoDiagnostics.defaults = previous
            defaults.removePersistentDomain(forName: name)
        }
        return defaults
    }

    func test_nothingIsRecordedAtFirst() {
        _ = useEmptyDefaults()
        XCTAssertNil(TypoDiagnostics.timing(for: .small))
        XCTAssertNil(TypoDiagnostics.memory)
        XCTAssertEqual(TypoDiagnostics.selectedModel, .small)
    }

    func test_keepsLastSlowestAndPeak() {
        _ = useEmptyDefaults()
        TypoDiagnostics.record(duration: .milliseconds(900), model: .small, memory: .init(footprint: 50, peak: 80))
        TypoDiagnostics.record(duration: .milliseconds(300), model: .small, memory: .init(footprint: 40, peak: 60))
        XCTAssertEqual(TypoDiagnostics.timing(for: .small), .init(lastMilliseconds: 300, slowestMilliseconds: 900, count: 2))
        XCTAssertEqual(TypoDiagnostics.memory, .init(footprint: 40, peak: 80))
        XCTAssertNil(TypoDiagnostics.timing(for: .xsmall))
        TypoDiagnostics.reset()
        XCTAssertNil(TypoDiagnostics.timing(for: .small))
        XCTAssertNil(TypoDiagnostics.memory)
    }

    func test_storesOnlyNumbersAndTheModelName() {
        let defaults = useEmptyDefaults()
        TypoDiagnostics.selectedModel = .xsmall
        TypoDiagnostics.record(duration: .seconds(1), model: .xsmall, memory: .init(footprint: 1, peak: 2))
        XCTAssertEqual(TypoDiagnostics.selectedModel, .xsmall)
        let stored = defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("naokey.") }
        XCTAssertEqual(Set(stored.keys), ["naokey.typo.model", "naokey.typo.timing.xsmall", "naokey.typo.memory"])
        for (key, value) in stored {
            if key == "naokey.typo.model" {
                XCTAssertEqual(value as? String, "xsmall")
            } else {
                XCTAssertNotNil(value as? [Int], key)
            }
        }
    }
}
