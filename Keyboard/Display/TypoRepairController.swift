import Foundation
import KanaKanjiConverterModule
import KeyboardExtensionUtils
import KeyboardViews
import SwiftUtils

/// What the controller needs from the keyboard's input handling.
@MainActor
protocol TypoRepairHost: AnyObject {
    var typoComposingText: ComposingText { get }
    /// Japanese romaji input with the cursor at the end and nothing selected.
    var isTypoRepairEligible: Bool { get }
    /// Text in the document before the input being composed.
    var typoLeftContext: String { get }
    /// Replaces the input being composed and converts it again, without committing any part of it.
    func replaceComposingText(_ composingText: ComposingText)
    /// Replaces text that was just committed. Returns false when the document no longer ends with it.
    func replaceCommittedText(_ committed: String, with original: String) -> Bool
    func showTypoUndo(_ item: TypoUndoItem?)
    func showTypoSuggestion(_ candidate: Candidate)
}

/// The "put it back as I typed it" button.
struct TypoUndoItem: ResultViewItemData {
    let original: String
    var inputable: Bool { true }
    var label: ResultViewItemLabelStyle { .text("↩︎ " + original) }
    #if DEBUG
    func getDebugInformation() -> String { "TypoUndoItem" }
    #endif
}

/// Runs typo repair when typing pauses and applies the results, discarding any that arrive too late.
@MainActor
final class TypoRepairController {
    static let pause: Duration = .milliseconds(350)

    private enum Undo {
        /// The repair is still part of the input being composed.
        case composing(range: Range<Int>, repaired: [ComposingText.InputElement], original: [ComposingText.InputElement], originalText: String)
        /// The repair happened while committing.
        case committed(text: String, originalText: String)
    }

    private struct PendingRepair {
        var signature: [String]
        var range: Range<Int>
        var corrected: String
    }

    private let corrector: any TypoCorrecting
    private let isEnabled: @MainActor () -> Bool
    private let modelURL: @MainActor () -> URL
    private let isEnglishWord: @MainActor (String) -> Bool
    /// Why a correction may not run now, checked just before it starts.
    private let hasEnoughMemory: @MainActor () -> Bool
    private let record: @MainActor (_ duration: Duration, _ modelURL: URL) -> Void
    private let pause: Duration
    weak var host: (any TypoRepairHost)?

    /// Grows on every change of the input; a result is only used if it has not grown since the request.
    private var generation = 0
    private var signature: [String] = []
    /// Input elements at the front that have been dealt with.
    private var settled: [String] = []
    /// Set after an undo: the user wants this input as it is.
    private var isSuppressed = false
    private var task: Task<Void, Never>?
    private var pending: PendingRepair?
    private var suggestion: Candidate?
    private var undo: Undo?
    private var wasEligible = false

    init(
        corrector: any TypoCorrecting,
        isEnabled: @escaping @MainActor () -> Bool,
        modelURL: @escaping @MainActor () -> URL,
        isEnglishWord: @escaping @MainActor (String) -> Bool,
        hasEnoughMemory: @escaping @MainActor () -> Bool = { true },
        record: @escaping @MainActor (Duration, URL) -> Void = { _, _ in },
        pause: Duration = TypoRepairController.pause
    ) {
        self.corrector = corrector
        self.isEnabled = isEnabled
        self.modelURL = modelURL
        self.isEnglishWord = isEnglishWord
        self.hasEnoughMemory = hasEnoughMemory
        self.record = record
        self.pause = pause
    }

    /// Lets tests wait for the scheduled correction, including any follow-up it scheduled.
    func waitUntilIdle() async {
        var previous: Int
        repeat {
            previous = self.generation
            await self.task?.value
        } while previous != self.generation
    }

    // MARK: Events from the input handling

    /// Call after the composed input was converted and displayed.
    func composingTextDidChange() {
        guard let host, self.isEnabled() else {
            self.reset()
            return
        }
        let elements = host.typoComposingText.input
        let newSignature = Self.signature(of: elements)
        let isEligible = host.isTypoRepairEligible
        if newSignature.isEmpty {
            self.isSuppressed = false
        }
        if newSignature != self.signature || isEligible != self.wasEligible {
            self.wasEligible = isEligible
            self.generation += 1
            self.task?.cancel()
            self.pending = nil
            self.suggestion = nil
            self.settled = Self.stillSettled(self.settled, in: newSignature)
            self.signature = newSignature
            if case let .composing(range, repaired, _, _) = self.undo,
               !(range.upperBound <= newSignature.count && Array(newSignature[range]) == Self.signature(of: repaired)) {
                self.undo = nil
            }
            self.schedule()
        }
        self.present()
    }

    /// Call when the keyboard is closed: nothing can be undone afterwards.
    func keyboardDidClose() {
        self.undo = nil
        self.compositionDidEnd()
    }

    /// Frees the model; the next correction loads it again.
    func releaseModel() {
        self.corrector.release()
    }

    /// Call when the composed input was committed or thrown away.
    func compositionDidEnd() {
        self.generation += 1
        self.task?.cancel()
        self.signature = []
        self.settled = []
        self.isSuppressed = false
        self.pending = nil
        self.suggestion = nil
        if case .composing = self.undo {
            self.undo = nil
        }
        self.present()
    }

    /// The committed text that the undo button would put back, if any.
    var committedRepairText: String? {
        if case let .committed(text, _) = self.undo {
            return text
        }
        return nil
    }

    /// Call when the user does something else: the undo of an already committed repair expires.
    func userDidAct() {
        if case .committed = self.undo {
            self.undo = nil
            self.present()
        }
    }

    /// Applies a repair that waits for conversion or commit. Returns the text as it was typed.
    func applyPendingRepair() -> String? {
        guard let host, self.isEnabled(), host.isTypoRepairEligible, let pending = self.pending,
              pending.signature == Self.signature(of: host.typoComposingText.input) else {
            return nil
        }
        let originalText = host.typoComposingText.convertTarget
        self.pending = nil
        self.replace(range: pending.range, with: pending.corrected, in: host)
        return originalText
    }

    /// Call after committing input that `applyPendingRepair` had just repaired.
    func didCommitRepair(text: String, originalText: String) {
        self.undo = .committed(text: text, originalText: originalText)
        self.present()
    }

    func isSuggestion(_ candidate: Candidate) -> Bool {
        candidate == self.suggestion
    }

    func performUndo() {
        guard let host, let undo = self.undo else {
            return
        }
        self.undo = nil
        switch undo {
        case let .composing(range, repaired, original, _):
            var elements = host.typoComposingText.input
            guard range.upperBound <= elements.count, Self.signature(of: Array(elements[range])) == Self.signature(of: repaired) else {
                break
            }
            elements.replaceSubrange(range, with: original)
            self.isSuppressed = true
            var composingText = ComposingText()
            composingText.insertAtCursorPosition(elements)
            host.replaceComposingText(composingText)
        case let .committed(text, originalText):
            _ = host.replaceCommittedText(text, with: originalText)
        }
        self.present()
    }

    // MARK: Correction

    private func reset() {
        self.task?.cancel()
        self.generation += 1
        self.signature = []
        self.settled = []
        self.pending = nil
        self.suggestion = nil
        if self.undo != nil {
            self.undo = nil
            self.present()
        }
    }

    private func schedule() {
        guard let host, host.isTypoRepairEligible, !self.isSuppressed, !self.signature.isEmpty else {
            return
        }
        let generation = self.generation
        self.task = Task { [weak self, pause] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else {
                return
            }
            await self?.correct(generation: generation)
        }
    }

    private func isCurrent(_ generation: Int) -> Bool {
        guard let host, self.isEnabled(), host.isTypoRepairEligible else {
            return false
        }
        return generation == self.generation && self.signature == Self.signature(of: host.typoComposingText.input)
    }

    private func correct(generation: Int) async {
        guard self.isCurrent(generation), let host else {
            return
        }
        let elements = host.typoComposingText.input
        let typed = elements.map(Self.romajiCharacter)
        guard let plan = TypoRepairPolicy.plan(typed: typed, from: self.settled.count, isEnglishWord: { self.isEnglishWord($0) }),
              self.hasEnoughMemory() else {
            return
        }
        var preceding = ComposingText()
        preceding.insertAtCursorPosition(Array(elements[..<plan.range.lowerBound]))
        let leftContext = String((host.typoLeftContext + preceding.convertTarget).suffix(20))
        let modelURL = self.modelURL()

        let clock = ContinuousClock()
        let start = clock.now
        guard let proposals = await self.corrector.proposals(for: plan.letters, leftContext: leftContext, modelURL: modelURL) else {
            return
        }
        self.record(clock.now - start, modelURL)
        guard self.isCurrent(generation) else {
            return
        }

        guard let corrected = TypoRepairPolicy.choose(proposals, for: plan) else {
            // A finished segment the model cannot repair is left alone for good, so that later ones get their turn.
            if plan.range.upperBound < self.signature.count, case .repairNow = plan {
                self.settled = Array(self.signature[..<plan.range.upperBound])
                self.schedule()
            }
            return
        }
        switch plan {
        case .repairNow:
            self.replace(range: plan.range, with: corrected, in: host)
        case .repairOnCommit:
            self.pending = PendingRepair(signature: self.signature, range: plan.range, corrected: corrected)
            await self.suggest(corrected, for: plan.range, generation: generation, leftContext: leftContext, modelURL: modelURL)
        case .suggest:
            await self.suggest(corrected, for: plan.range, generation: generation, leftContext: leftContext, modelURL: modelURL)
        }
    }

    private func suggest(_ corrected: String, for range: Range<Int>, generation: Int, leftContext: String, modelURL: URL) async {
        guard let host else {
            return
        }
        let typedElements = host.typoComposingText.input
        var elements = typedElements
        elements.replaceSubrange(range, with: Self.elements(corrected))
        var repaired = ComposingText()
        repaired.insertAtCursorPosition(elements)
        let converted = await self.corrector.convert(repaired, leftContext: String(host.typoLeftContext.suffix(20)), modelURL: modelURL)
        guard self.isCurrent(generation) else {
            return
        }
        var candidate = converted ?? Candidate(
            text: repaired.convertTarget,
            value: -18,
            composingCount: .inputCount(typedElements.count),
            lastMid: MIDData.一般.mid,
            data: [DicdataElement(word: repaired.convertTarget, ruby: repaired.convertTarget.toKatakana(), cid: CIDData.一般名詞.cid, mid: MIDData.一般.mid, value: -18)]
        )
        // Choosing the repaired reading consumes exactly what was typed.
        candidate.composingCount = .inputCount(typedElements.count)
        self.suggestion = candidate
        host.showTypoSuggestion(candidate)
    }

    private func replace(range: Range<Int>, with corrected: String, in host: any TypoRepairHost) {
        var elements = host.typoComposingText.input
        let original = Array(elements[range])
        let originalText = host.typoComposingText.convertTarget
        let repaired = Self.elements(corrected)
        elements.replaceSubrange(range, with: repaired)
        let repairedRange = range.lowerBound ..< range.lowerBound + repaired.count
        self.undo = .composing(range: repairedRange, repaired: repaired, original: original, originalText: originalText)
        // The repaired part is not looked at again.
        self.settled = Self.signature(of: Array(elements[..<repairedRange.upperBound]))
        var composingText = ComposingText()
        composingText.insertAtCursorPosition(elements)
        host.replaceComposingText(composingText)
        self.present()
    }

    private func present() {
        guard let host else {
            return
        }
        switch self.undo {
        case let .composing(_, _, _, originalText), let .committed(_, originalText):
            host.showTypoUndo(TypoUndoItem(original: originalText))
        case nil:
            host.showTypoUndo(nil)
        }
        if let suggestion {
            host.showTypoSuggestion(suggestion)
        }
    }

    // MARK: Helpers

    private static func elements(_ letters: String) -> [ComposingText.InputElement] {
        letters.map {
            ComposingText.InputElement(piece: .character(TypoRepairPolicy.keyboardCharacter($0)), inputStyle: .roman2kana)
        }
    }

    /// The typed character of an element of romaji input, nil for anything else.
    private static func romajiCharacter(_ element: ComposingText.InputElement) -> Character? {
        switch element.inputStyle {
        case .roman2kana, .mapped(id: .defaultRomanToKana):
            if case let .character(character) = element.piece {
                return TypoRepairPolicy.romajiCharacter(character)
            }
            return nil
        case .direct, .mapped:
            return nil
        }
    }

    private static func signature(of elements: [ComposingText.InputElement]) -> [String] {
        elements.map { "\($0.piece)\($0.inputStyle)" }
    }

    /// How much of the settled front survives a change of the input.
    private static func stillSettled(_ settled: [String], in signature: [String]) -> [String] {
        if signature.starts(with: settled) {
            return settled
        }
        if settled.starts(with: signature) {
            return signature // deleted back into the settled part
        }
        // The first clause was committed and left the composed input.
        for dropped in 1 ..< settled.count where signature.starts(with: settled.dropFirst(dropped)) {
            return Array(settled.dropFirst(dropped))
        }
        return []
    }
}
