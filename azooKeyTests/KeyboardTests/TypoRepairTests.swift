import AzooKeyUtils
import KanaKanjiConverterModuleWithDefaultDictionary
import KeyboardExtensionUtils
import KeyboardViews
import SwiftUtils
import UIKit
import XCTest

/// Stands in for the language model, so that the handling around it can be tested exactly.
@MainActor
private final class FakeCorrector: TypoCorrecting {
    /// Romaji as typed → romaji the "model" proposes.
    var repairs: [String: String] = [:]
    /// Reading of a repaired input → its conversion.
    var conversions: [String: String] = [:]
    private(set) var requests: [(letters: String, leftContext: String)] = []
    /// Runs while the "model is computing".
    var whileComputing: (() -> Void)?

    func proposals(for letters: String, leftContext: String, modelURL _: URL) async -> [TypoProposal]? {
        self.requests.append((letters, leftContext))
        let change = self.whileComputing
        self.whileComputing = nil
        change?()
        return self.repairs[letters].map { [TypoProposal(correctedInput: $0, score: -1)] } ?? []
    }

    func convert(_ composingText: ComposingText, leftContext _: String, modelURL _: URL) async -> Candidate? {
        let reading = composingText.convertTarget
        guard let text = self.conversions[reading] else {
            return nil
        }
        return Candidate(
            text: text,
            value: -10,
            composingCount: .inputCount(composingText.input.count),
            lastMid: MIDData.一般.mid,
            data: [DicdataElement(word: text, ruby: reading.toKatakana(), cid: CIDData.一般名詞.cid, mid: MIDData.一般.mid, value: -10)]
        )
    }

    nonisolated func release() {}
}

/// A keyboard with a document, a candidate bar and the typo repair wired as in the app.
@MainActor
private final class Keyboard {
    let manager = InputManager()
    let proxy = DocumentProxy()
    var model = ResultModel()

    init(corrector: any TypoCorrecting, document: String = "", modelURL: (@MainActor () -> URL)? = nil) {
        self.proxy.insertText(document)
        self.manager.setTextDocumentProxy(.mainProxy(self.proxy))
        self.manager.setUpdateResult { [weak self] update in
            guard let self else {
                return
            }
            update(&self.model)
        }
        self.manager.typoRepair = InputManager.makeTypoRepairController(corrector: corrector, modelURL: modelURL, pause: .milliseconds(1))
    }

    func type(_ text: String) {
        for character in text {
            self.manager.input(text: String(character), inputStyle: .roman2kana)
        }
    }

    func pause() async {
        await self.manager.typoRepair.waitUntilIdle()
    }

    var composing: String {
        self.manager.composingText.convertTarget
    }

    var document: String {
        self.proxy.documentContextBeforeInput ?? ""
    }

    var undoLabel: String? {
        self.model.typoUndo?.textualRepresentation
    }
}

private final class DocumentProxy: NSObject, UITextDocumentProxy {
    private var text = ""
    private var cursor = 0
    var documentIdentifier = UUID()
    var documentInputMode: UITextInputMode? { nil }
    var selectedText: String? { nil }
    var hasText: Bool { !text.isEmpty }
    var documentContextBeforeInput: String? { (text as NSString).substring(to: cursor) }
    var documentContextAfterInput: String? { (text as NSString).substring(from: cursor) }

    func insertText(_ insertedText: String) {
        text = documentContextBeforeInput! + insertedText + documentContextAfterInput!
        cursor += insertedText.utf16.count
    }

    func deleteBackward() {
        let before = String(documentContextBeforeInput!.dropLast())
        text = before + documentContextAfterInput!
        cursor = before.utf16.count
    }

    func adjustTextPosition(byCharacterOffset offset: Int) {
        cursor = max(0, min(cursor + offset, text.utf16.count))
    }

    func setMarkedText(_: String, selectedRange _: NSRange) {}

    func unmarkText() {}
}

/// Fixes the settings the tests depend on and restores them afterwards.
@MainActor
class TypoRepairTestCase: XCTestCase {
    func useSettings(typoRepair: Bool = true, liveConversion: Bool = false) {
        @KeyboardSetting(.enableTypoRepair) var enabled
        @KeyboardSetting(.liveConversion) var live
        @KeyboardSetting(.markedTextSetting) var markedText
        let previous = (enabled, live, markedText)
        enabled = typoRepair
        live = liveConversion
        markedText = .disabled
        let name = "TypoRepairTests.\(UUID().uuidString)"
        let previousDefaults = TypoDiagnostics.defaults
        TypoDiagnostics.defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { @MainActor in
            @KeyboardSetting(.enableTypoRepair) var enabled
            @KeyboardSetting(.liveConversion) var live
            @KeyboardSetting(.markedTextSetting) var markedText
            (enabled, live, markedText) = previous
            TypoDiagnostics.defaults.removePersistentDomain(forName: name)
            TypoDiagnostics.defaults = previousDefaults
        }
    }
}

/// The handling around the model: these use a fake corrector, not real model output.
@MainActor
final class TypoRepairHandlingTests: TypoRepairTestCase {
    func testLettersLeftInTheMiddleAreRepairedAndCanBeUndone() async {
        useSettings()
        let corrector = FakeCorrector()
        corrector.repairs = ["iikanjkni": "iikanjini"]
        let keyboard = Keyboard(corrector: corrector)
        keyboard.type("iikanjkni")
        let typed = keyboard.composing
        XCTAssertNil(keyboard.undoLabel)

        await keyboard.pause()
        XCTAssertEqual(keyboard.composing, "いいかんじに")
        XCTAssertEqual(keyboard.undoLabel, "↩︎ " + typed)

        keyboard.manager.typoRepair.performUndo()
        XCTAssertEqual(keyboard.composing, typed)
        XCTAssertNil(keyboard.undoLabel)
        await keyboard.pause()
        XCTAssertEqual(keyboard.composing, typed, "an undone repair must not come back")
        XCTAssertEqual(corrector.requests.count, 1)

        // The next composition is repaired again.
        _ = keyboard.manager.enter()
        keyboard.type("iikanjkni")
        await keyboard.pause()
        XCTAssertEqual(keyboard.composing, "いいかんじに")
    }

    func testRepairAlsoWorksWithLiveConversion() async {
        useSettings(liveConversion: true)
        let corrector = FakeCorrector()
        corrector.repairs = ["wazsto": "wazato"]
        let keyboard = Keyboard(corrector: corrector)
        keyboard.type("wazsto")
        await keyboard.pause()
        XCTAssertEqual(keyboard.composing, "わざと")
        _ = keyboard.manager.enter()
        XCTAssertTrue(keyboard.composing.isEmpty)
        XCTAssertFalse(keyboard.document.contains("s"), keyboard.document)
    }

    func testTrailingLettersWaitUntilCommit() async {
        useSettings()
        let corrector = FakeCorrector()
        corrector.repairs = ["tp": "to"]
        let keyboard = Keyboard(corrector: corrector)
        keyboard.type("tp")
        await keyboard.pause()
        XCTAssertEqual(keyboard.composing, "tp", "nothing changes while the input may still go on")

        _ = keyboard.manager.enter()
        XCTAssertEqual(keyboard.document, "と")
        XCTAssertEqual(keyboard.undoLabel, "↩︎ tp")

        keyboard.manager.typoRepair.performUndo()
        XCTAssertEqual(keyboard.document, "tp")
        XCTAssertNil(keyboard.undoLabel)
    }

    func testUndoAfterCommittingWithTheSpaceKey() async {
        useSettings()
        let corrector = FakeCorrector()
        corrector.repairs = ["tp": "to"]
        let keyboard = Keyboard(corrector: corrector)
        keyboard.type("tp")
        await keyboard.pause()
        keyboard.manager.input(text: " ", inputStyle: .roman2kana)
        XCTAssertEqual(keyboard.document, "と ")
        keyboard.manager.typoRepair.performUndo()
        XCTAssertEqual(keyboard.document, "tp ")
    }

    func testTheConversionKeyRepairsTrailingLetters() async {
        useSettings()
        let corrector = FakeCorrector()
        corrector.repairs = ["kyouk": "kyouha"]
        let keyboard = Keyboard(corrector: corrector)
        keyboard.type("kyouk")
        let typed = keyboard.composing
        await keyboard.pause()
        XCTAssertEqual(keyboard.composing, typed)
        XCTAssertNotNil(keyboard.manager.typoRepair.applyPendingRepair())
        XCTAssertEqual(keyboard.composing, "きょうは")
    }

    func testClosingTheKeyboardCommitsWhatWasTyped() async {
        useSettings()
        let corrector = FakeCorrector()
        corrector.repairs = ["tp": "to"]
        let keyboard = Keyboard(corrector: corrector)
        keyboard.type("tp")
        await keyboard.pause()
        keyboard.manager.closeKeyboard()
        XCTAssertEqual(keyboard.document, "tp")
        XCTAssertNil(keyboard.undoLabel)
    }

    func testReadableInputKeepsWhatWasTypedFirstAndOffersTheRepairSecond() async {
        useSettings()
        // "ー" is what the long vowel key types; the model sees it as "-".
        let cases: [(typed: String, letters: String, repaired: String, reading: String, text: String, document: String)] = [
            ("bimyoikana", "bimyoikana", "bimyoukana", "びみょうかな", "微妙かな", ""),
            ("kiーboーfo", "ki-bo-fo", "ki-bo-do", "きーぼーど", "キーボード", ""),
            ("tatte", "tatte", "yatte", "やって", "やって", "上手く")
        ]
        for item in cases {
            let corrector = FakeCorrector()
            corrector.repairs = [item.letters: item.repaired]
            corrector.conversions = [item.reading: item.text]
            let keyboard = Keyboard(corrector: corrector, document: item.document)
            keyboard.type(item.typed)
            let typed = keyboard.composing
            let firstCandidate = keyboard.model.resultTexts.first

            await keyboard.pause()
            XCTAssertEqual(keyboard.composing, typed, item.typed)
            XCTAssertEqual(keyboard.model.resultTexts.first, firstCandidate, item.typed)
            XCTAssertNotEqual(firstCandidate, item.text, item.typed)
            XCTAssertEqual(keyboard.model.resultTexts.dropFirst().first, item.text, item.typed)
            XCTAssertNil(keyboard.undoLabel, item.typed)
            XCTAssertEqual(corrector.requests.first?.leftContext, item.document, item.typed)
            XCTAssertEqual(corrector.requests.first?.letters, item.letters, item.typed)
        }
    }

    func testIntentionalLatinWordsNeverReachTheModel() async {
        useSettings()
        for letters in ["pc", "ok", "line", "wifi", "pcwotukau", "kyouhaokdesu", "linedeokuru", "ienowifiga"] {
            let corrector = FakeCorrector()
            // A model that would rewrite anything it is asked about.
            corrector.repairs = [letters: "osekkai"]
            let keyboard = Keyboard(corrector: corrector)
            keyboard.type(letters)
            let typed = keyboard.composing
            await keyboard.pause()
            XCTAssertTrue(corrector.requests.isEmpty, letters)
            XCTAssertEqual(keyboard.composing, typed, letters)
            _ = keyboard.manager.enter()
            XCTAssertEqual(keyboard.document, typed, letters)
        }
    }

    func testResultsAreDiscardedWhenTheInputChangesWhileComputing() async {
        useSettings()
        let changes: [(name: String, change: (InputManager) -> Void, expected: String)] = [
            ("typed", { $0.input(text: "a", inputStyle: .roman2kana) }, "a"),
            ("deleted", { $0.deleteBackward(convertTargetCount: 1) }, "d"),
            ("committed", { _ = $0.enter() }, "c")
        ]
        for item in changes {
            let corrector = FakeCorrector()
            corrector.repairs = ["iikanjkni": "iikanjini"]
            let keyboard = Keyboard(corrector: corrector)
            keyboard.type("iikanjkni")
            let typed = keyboard.composing
            corrector.whileComputing = { item.change(keyboard.manager) }
            await keyboard.pause()

            XCTAssertNil(keyboard.undoLabel, item.name)
            switch item.expected {
            case "a": XCTAssertEqual(keyboard.composing, typed + "あ", item.name)
            case "d": XCTAssertEqual(keyboard.composing, String(typed.dropLast()), item.name)
            default:
                XCTAssertTrue(keyboard.composing.isEmpty, item.name)
                XCTAssertEqual(keyboard.document, typed, item.name)
            }
        }
    }

    func testSettingOffNeverCallsTheModelAndLeavesConversionAsItWas() async {
        for letters in ["iikanjkni", "bimyoikana", "kyouhaiitenki", "tp"] {
            // The reference: the repair is on, but the model has nothing to say.
            useSettings(typoRepair: true)
            let reference = Keyboard(corrector: FakeCorrector())
            reference.type(letters)
            await reference.pause()
            let expectedCandidates = reference.model.resultTexts
            _ = reference.manager.enter()

            useSettings(typoRepair: false)
            let corrector = FakeCorrector()
            corrector.repairs = [letters: "osekkai"]
            corrector.conversions = ["おせっかい": "お節介"]
            let keyboard = Keyboard(corrector: corrector)
            keyboard.type(letters)
            await keyboard.pause()

            var untouched = ComposingText()
            for character in letters {
                untouched.insertAtCursorPosition(String(character), inputStyle: .roman2kana)
            }
            XCTAssertEqual(keyboard.manager.composingText.input.map(\.piece), untouched.input.map(\.piece), letters)
            XCTAssertEqual(keyboard.manager.composingText.input.map(\.inputStyle), untouched.input.map(\.inputStyle), letters)
            XCTAssertEqual(keyboard.model.resultTexts, expectedCandidates, letters)
            XCTAssertNil(keyboard.undoLabel, letters)
            XCTAssertNil(keyboard.manager.typoRepair.applyPendingRepair(), letters)
            _ = keyboard.manager.enter()
            XCTAssertEqual(keyboard.document, reference.document, letters)
            XCTAssertTrue(corrector.requests.isEmpty, letters)
        }
    }

    func testACorrectionRecordsOnlyItsDuration() async {
        useSettings()
        let corrector = FakeCorrector()
        corrector.repairs = ["wazsto": "wazato"]
        let keyboard = Keyboard(corrector: corrector)
        keyboard.type("wazsto")
        await keyboard.pause()
        XCTAssertEqual(TypoDiagnostics.timing(for: .small)?.count, 1)
        XCTAssertNotNil(TypoDiagnostics.memory)
    }
}

/// The same slips with the real model that ships in the keyboard. No fake output here.
@MainActor
final class TypoRepairModelTests: TypoRepairTestCase {
    private func modelURL() throws -> URL {
        let plugIns = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let url = plugIns.appendingPathComponent("Keyboard.appex/zenz-v3.2-small-gguf/ggml-model-Q5_K_M.gguf")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "the model must be bundled: \(url.path)")
        return url
    }

    private func engine() -> ZenzTypoCorrectionEngine {
        ZenzTypoCorrectionEngine(sharedContainerURL: FileManager.default.temporaryDirectory)
    }

    func testRepairsTheReportedSlips() async throws {
        let modelURL = try modelURL()
        let engine = engine()
        let words = EnglishWordChecker()
        let cases: [(typed: String, leftContext: String, reading: String)] = [
            ("iikanjkni", "", "いいかんじに"),
            ("bimyoikana", "", "びみょうかな"),
            ("wazsto", "", "わざと"),
            ("tp", "", "と"),
            ("ki-bo-fo", "", "きーぼーど"),
            ("tatte", "上手く", "やって")
        ]
        for item in cases {
            let plan = try XCTUnwrap(TypoRepairPolicy.plan(typed: item.typed.map { $0 }, from: 0, isEnglishWord: { words.isEnglishWord($0) }), item.typed)
            let proposals = await engine.proposals(for: plan.letters, leftContext: item.leftContext, modelURL: modelURL)
            let chosen = TypoRepairPolicy.choose(try XCTUnwrap(proposals, item.typed), for: plan)
            XCTAssertEqual(chosen.map(TypoRepairPolicy.kana), item.reading, "\(item.typed): \(proposals ?? [])")
        }
    }

    func testEndToEndWithTheRealModel() async throws {
        useSettings()
        let modelURL = try modelURL()
        let keyboard = Keyboard(corrector: engine(), modelURL: { modelURL })
        keyboard.type("iikanjkni")
        await keyboard.pause()
        XCTAssertEqual(keyboard.composing, "いいかんじに")
        XCTAssertNotNil(keyboard.undoLabel)
        _ = keyboard.manager.enter()

        keyboard.type("bimyoikana")
        await keyboard.pause()
        XCTAssertEqual(keyboard.composing, "びみょいかな")
        // The next candidate is the repaired reading, with or without kanji.
        let second = keyboard.model.resultTexts.dropFirst().first
        XCTAssertTrue(
            second == "微妙かな" || second == "びみょうかな",
            "\(keyboard.model.resultTexts.prefix(3))"
        )

        // The same for "tatte" after "上手く": kept as typed, the repair offered next.
        _ = keyboard.manager.enter()
        let context = Keyboard(corrector: engine(), modelURL: { modelURL }, document: "上手く")
        context.type("tatte")
        await context.pause()
        XCTAssertEqual(context.composing, "たって")
        XCTAssertEqual(context.model.resultTexts.dropFirst().first, "やって", "\(context.model.resultTexts.prefix(3))")

        _ = context.manager.enter()
        let longVowel = Keyboard(corrector: engine(), modelURL: { modelURL })
        longVowel.type("kiーboーfo")
        await longVowel.pause()
        let repaired = longVowel.model.resultTexts.dropFirst().first
        XCTAssertTrue(repaired == "キーボード" || repaired == "きーぼーど", "\(longVowel.model.resultTexts.prefix(3))")
    }

    func testRealSpellCheckerDoesNotProtectTheReportedSlips() {
        let words = EnglishWordChecker()
        XCTAssertTrue(words.isEnglishWord("meeting"))
        for typed in ["iikanjkni", "bimyoikana", "wazsto", "ki-bo-fo", "tatte"] {
            XCTAssertFalse(TypoRepairPolicy.isProtected(typed, isEnglishWord: { words.isEnglishWord($0) }), typed)
        }
    }
}
