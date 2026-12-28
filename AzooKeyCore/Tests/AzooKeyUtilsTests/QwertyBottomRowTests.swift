import AzooKeyUtils
import CustardKit
@testable import KeyboardViews
import XCTest

final class QwertyBottomRowTests: XCTestCase {
    private struct Key {
        var x: Double
        var width: Double
        var key: CustardInterfaceKey
    }

    private func bottomRow(_ custard: Custard) -> [Key] {
        custard.interface.keys.compactMap { position, key -> Key? in
            guard case let .gridFit(value) = position, value.y == 3 else {
                return nil
            }
            return Key(x: value.x, width: value.width, key: key)
        }
        .sorted { $0.x < $1.x }
    }

    private func pressActions(_ key: CustardInterfaceKey) -> [CodableActionData] {
        if case let .custom(value) = key {
            return value.press_actions
        }
        return []
    }

    private func longPressActions(_ key: CustardInterfaceKey) -> [[CodableActionData]] {
        if case let .custom(value) = key {
            return value.variations.map(\.key.press_actions)
        }
        return []
    }

    private func assertBottomRow(_ custard: Custard, comma: String, fullStop: String, longPress: [String], file: StaticString = #filePath, line: UInt = #line) {
        let row = bottomRow(custard)
        XCTAssertEqual(row.count, 5, file: file, line: line)
        guard row.count == 5 else {
            return
        }
        XCTAssertEqual(row.map(\.width), [1.3, 1.0, 4.8, 1.0, 1.9], file: file, line: line)
        for (actual, expected) in zip(row.map(\.x), [0, 1.3, 2.3, 7.1, 8.1]) {
            XCTAssertEqual(actual, expected, accuracy: 0.0001, file: file, line: line)
        }
        XCTAssertEqual(pressActions(row[0].key), [.moveTab(.system(.qwerty_numbers))], file: file, line: line)
        XCTAssertEqual(pressActions(row[1].key), [.input(comma)], file: file, line: line)
        XCTAssertEqual(row[2].key, .system(.qwertySpace), file: file, line: line)
        XCTAssertEqual(pressActions(row[3].key), [.input(fullStop)], file: file, line: line)
        XCTAssertEqual(longPressActions(row[3].key), longPress.map { [.input($0)] }, file: file, line: line)
        XCTAssertEqual(row[4].key, .system(.enter), file: file, line: line)
        XCTAssertFalse(custard.interface.keys.values.contains(.system(.qwertyDynamicChange)), "the #+= key must be gone", file: file, line: line)
    }

    private var englishScreens: [Custard] {
        [
            .qwertyEnglish,
            .qwertyEnglish(useShiftKey: false, useDeprecatedShiftKeyBehavior: false),
            .qwertyEnglish(useShiftKey: true, useDeprecatedShiftKeyBehavior: false),
            .qwertyEnglish(useShiftKey: true, useDeprecatedShiftKeyBehavior: true)
        ]
    }

    func test_japaneseBottomRow() {
        assertBottomRow(.qwertyJapanese, comma: "、", fullStop: "。", longPress: ["。", "？", "！", "・", "…"])
    }

    func test_englishBottomRowWithEveryShiftKeySetting() {
        for screen in englishScreens {
            assertBottomRow(screen, comma: ",", fullStop: ".", longPress: [".", "?", "!"])
        }
    }

    func test_shiftKeySettingsKeepTheirShiftKeyAndTheNumberScreen() {
        for (index, screen) in englishScreens.enumerated() {
            let keys = Array(screen.interface.keys.values)
            let usesShiftKey = index >= 2
            XCTAssertEqual(keys.filter { $0 == .system(.qwertyShift) }.count, usesShiftKey ? 1 : 0, "setting \(index)")
            XCTAssertTrue(keys.contains { pressActions($0) == [.moveTab(.system(.qwerty_numbers))] }, "setting \(index)")
        }
    }

    func test_numberScreenLeadsToSymbolsAndBack() {
        for showsGlobeKey in [false, true] {
            let numbers = Custard.qwertyNumbers(customKeys: .defaultValue, showsGlobeKey: showsGlobeKey)
            XCTAssertTrue(numbers.interface.keys.values.contains { pressActions($0) == [.moveTab(.system(.qwerty_symbols))] })
            let symbols = Custard.qwertySymbols(showsGlobeKey: showsGlobeKey)
            XCTAssertTrue(symbols.interface.keys.values.contains { pressActions($0) == [.moveTab(.system(.qwerty_numbers))] })
        }
    }
}
