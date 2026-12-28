import AzooKeyUtils
import CustardKit
@testable import KeyboardViews
import XCTest

/// Returning from the number or symbol screen must lead back to the language screen the user came from.
///
/// The tests press the keys of the real screen layouts and judge the tab they lead to,
/// so every key that goes back to a language screen is covered.
@MainActor
final class ReturnToOriginLanguageTests: XCTestCase {
    private typealias Extension = AzooKeyKeyboardViewExtension

    private struct NoCustard: CustardManagerProtocol {
        struct Missing: Error {}
        func custard(identifier _: String) throws -> Custard { throw Missing() }
        func tabbar(identifier _: Int) throws -> TabBarData { throw Missing() }
    }

    private struct QwertyTabs: TabManagerConfiguration {
        var japaneseLayout: LanguageLayout { .qwerty }
        var englishLayout: LanguageLayout { .qwerty }
        var custardManager: any CustardManagerProtocol { NoCustard() }
    }

    private enum Origin: CaseIterable {
        case japanese
        case english

        var tab: CustardKit.TabData.SystemTab {
            switch self {
            case .japanese: .user_japanese
            case .english: .user_english
            }
        }

        var expected: KeyboardTab.ExistentialTab {
            switch self {
            case .japanese: .qwerty_hira
            case .english: .qwerty_abc
            }
        }
    }

    private static let languageTabs: [CustardKit.TabData] = [
        .system(.user_japanese),
        .system(.user_english),
        .system(.qwerty_japanese),
        .system(.qwerty_english)
    ]

    private func makeStates(needsInputModeSwitchKey: Bool = false) -> VariableStates {
        SemiStaticStates.shared.setNeedsInputModeSwitchKey(needsInputModeSwitchKey)
        addTeardownBlock { @MainActor in
            SemiStaticStates.shared.setNeedsInputModeSwitchKey(true)
        }
        return VariableStates(
            interfaceWidth: 390,
            orientation: .vertical,
            clipboardHistoryManagerConfig: ClipboardHistoryManagerConfig(),
            tabManagerConfig: QwertyTabs(),
            userDefaults: UserDefaults(suiteName: "ReturnToOriginLanguageTests.\(UUID().uuidString)")!,
            layoutIdiom: .phone
        )
    }

    private func currentLayout(_ states: VariableStates) -> CustardInterface {
        switch states.tabManager.existentialTab() {
        case .qwerty_hira: Custard.qwertyJapanese.interface
        case .qwerty_abc: Custard.qwertyEnglish.interface
        case .qwerty_numbers: Custard.qwertyNumbers(customKeys: .defaultValue, showsGlobeKey: SemiStaticStates.shared.needsInputModeSwitchKey).interface
        case .qwerty_symbols: Custard.qwertySymbols(showsGlobeKey: SemiStaticStates.shared.needsInputModeSwitchKey).interface
        default: fatalError("unexpected tab \(states.tabManager.existentialTab())")
        }
    }

    /// The actions of every key of the current screen, in a stable order.
    private func keyActions(_ states: VariableStates) -> [[ActionType]] {
        currentLayout(states)
            .unifiedKeyModels(extension: Extension.self)
            .sorted { ($0.position.y, $0.position.x) < ($1.position.y, $1.position.x) }
            .map { $0.model.pressActions(variableStates: states) }
    }

    private func tabMoves(_ actions: [ActionType]) -> [CustardKit.TabData] {
        actions.compactMap {
            if case let .moveTab(tab) = $0 { tab } else { nil }
        }
    }

    /// Presses the key of the current screen that leads to `destination`.
    private func go(to destination: CustardKit.TabData.SystemTab, _ states: VariableStates, file: StaticString = #filePath, line: UInt = #line) {
        guard keyActions(states).contains(where: { tabMoves($0) == [.system(destination)] }) else {
            XCTFail("no key leads to \(destination) from \(states.tabManager.existentialTab())", file: file, line: line)
            return
        }
        states.setTab(.system(destination))
    }

    private func returnKeys(_ states: VariableStates) -> [CustardKit.TabData] {
        keyActions(states)
            .flatMap(tabMoves)
            .filter(Self.languageTabs.contains)
    }

    /// Walks from `origin` along `route`, then presses each return key in turn.
    private func assertEveryReturnKeyLeadsBack(
        from origin: Origin,
        route: [CustardKit.TabData.SystemTab],
        states: VariableStates,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        func walk() {
            states.setTab(.system(origin.tab))
            XCTAssertEqual(states.tabManager.existentialTab(), origin.expected, file: file, line: line)
            for destination in route {
                go(to: destination, states, file: file, line: line)
            }
        }
        walk()
        let count = returnKeys(states).count
        XCTAssertGreaterThan(count, 0, "no return key after \(route)", file: file, line: line)
        for index in 0 ..< count {
            walk()
            let destination = returnKeys(states)[index]
            states.setTab(destination)
            XCTAssertEqual(
                states.tabManager.existentialTab(),
                origin.expected,
                "origin \(origin), route \(route), return key \(index) led to \(destination)",
                file: file,
                line: line
            )
        }
    }

    func test_returnKeyLabelNamesTheDestination() {
        for needsInputModeSwitchKey in [false, true] {
            for origin in Origin.allCases {
                for route: [CustardKit.TabData.SystemTab] in [[.qwerty_numbers], [.qwerty_numbers, .qwerty_symbols]] {
                    let states = makeStates(needsInputModeSwitchKey: needsInputModeSwitchKey)
                    states.setTab(.system(origin.tab))
                    for destination in route {
                        go(to: destination, states)
                    }
                    var checked = 0
                    for (_, model) in currentLayout(states).unifiedKeyModels(extension: Extension.self) {
                        guard tabMoves(model.pressActions(variableStates: states)).contains(where: Self.languageTabs.contains) else {
                            continue
                        }
                        let label = model.label(width: 40, theme: Extension.ThemeExtension.default, states: states, color: nil)
                        guard case let .text(text) = label.labelType else {
                            XCTFail("the return key should name the language it leads to")
                            continue
                        }
                        XCTAssertEqual(text, origin == .japanese ? "あいう" : "ABC", "origin \(origin), route \(route)")
                        checked += 1
                    }
                    XCTAssertGreaterThan(checked, 0)
                }
            }
        }
    }

    func test_returnFromNumberScreen() {
        for origin in Origin.allCases {
            assertEveryReturnKeyLeadsBack(from: origin, route: [.qwerty_numbers], states: makeStates())
        }
    }

    func test_returnFromSymbolScreen() {
        for origin in Origin.allCases {
            assertEveryReturnKeyLeadsBack(from: origin, route: [.qwerty_numbers, .qwerty_symbols], states: makeStates())
        }
    }

    func test_returnAfterMovingBetweenNumberAndSymbolScreens() {
        for origin in Origin.allCases {
            let route: [CustardKit.TabData.SystemTab] = [.qwerty_numbers, .qwerty_symbols, .qwerty_numbers, .qwerty_symbols, .qwerty_numbers]
            assertEveryReturnKeyLeadsBack(from: origin, route: route, states: makeStates())
        }
    }

    func test_returnKeepsWorkingWhenSwitchedRepeatedly() {
        let states = makeStates()
        for _ in 0 ..< 3 {
            for origin in Origin.allCases {
                assertEveryReturnKeyLeadsBack(from: origin, route: [.qwerty_numbers], states: states)
                assertEveryReturnKeyLeadsBack(from: origin, route: [.qwerty_numbers, .qwerty_symbols], states: states)
            }
        }
    }

    func test_returnOnDevicesThatNeedTheGlobeKey() {
        for origin in Origin.allCases {
            let states = makeStates(needsInputModeSwitchKey: true)
            assertEveryReturnKeyLeadsBack(from: origin, route: [.qwerty_numbers], states: states)
            assertEveryReturnKeyLeadsBack(from: origin, route: [.qwerty_numbers, .qwerty_symbols], states: states)
        }
    }
}
