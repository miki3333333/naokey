import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import KeyboardExtensionUtils

/// Runs the language model away from the main thread.
protocol TypoCorrecting: Sendable {
    /// Returns nil when the request was overtaken by a newer one or the model could not run.
    func proposals(for letters: String, leftContext: String, modelURL: URL) async -> [TypoProposal]?
    /// Kana-kanji conversion of a repaired input, for showing it as a candidate.
    func convert(_ composingText: ComposingText, leftContext: String, modelURL: URL) async -> Candidate?
    /// Frees the model's working memory.
    func release()
}

/// The converter's experimental typo correction, with a converter and model context of its own.
///
/// The keyboard's normal conversion runs on the main thread. Sharing a model context with it would make
/// key presses wait for a running correction, so this engine never touches the keyboard's converter.
final class ZenzTypoCorrectionEngine: TypoCorrecting, @unchecked Sendable {
    static let beamSize = 10
    static let topK = 100
    static let inputStyle: InputStyle = .mapped(id: .defaultRomanToKana)

    private let queue = DispatchQueue(label: "typo-repair", qos: .userInitiated)
    /// Confined to `queue`.
    private var converter: KanaKanjiConverter?
    private let lock = NSLock()
    /// Guarded by `lock`.
    private var latestRequest = 0

    private let memoryDirectoryURL: URL
    private let sharedContainerURL: URL

    init(sharedContainerURL: URL) {
        self.sharedContainerURL = sharedContainerURL
        // Nothing is learned here; the converter only needs a writable directory of its own.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("typo-repair", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.memoryDirectoryURL = directory
    }

    /// The same model file under another URL gets a second context while the weights stay shared:
    /// contexts are cached by URL, weights by file path.
    static func contextURL(for modelURL: URL) -> URL {
        URL(string: modelURL.absoluteString + "#typo") ?? modelURL
    }

    private func options(leftContext: String, modelURL: URL) -> ConvertRequestOptions {
        ConvertRequestOptions(
            N_best: 10,
            requireJapanesePrediction: .disabled,
            requireEnglishPrediction: .disabled,
            keyboardLanguage: .ja_JP,
            learningType: .nothing,
            memoryDirectoryURL: self.memoryDirectoryURL,
            sharedContainerURL: self.sharedContainerURL,
            textReplacer: .empty,
            specialCandidateProviders: [],
            zenzaiMode: .on(
                weight: Self.contextURL(for: modelURL),
                inferenceLimit: 1,
                personalizationMode: nil,
                versionDependentMode: .v3(.init(leftSideContext: leftContext, maxLeftSideContextLength: 20))
            ),
            metadata: nil
        )
    }

    private func run<T: Sendable>(_ work: @escaping @Sendable (KanaKanjiConverter) -> T) async -> T {
        await withCheckedContinuation { continuation in
            self.queue.async {
                let converter = self.converter ?? KanaKanjiConverter.withDefaultDictionary()
                self.converter = converter
                continuation.resume(returning: autoreleasepool { work(converter) })
            }
        }
    }

    private func isLatest(_ request: Int) -> Bool {
        self.lock.withLock { self.latestRequest == request }
    }

    func proposals(for letters: String, leftContext: String, modelURL: URL) async -> [TypoProposal]? {
        let request = self.lock.withLock {
            self.latestRequest += 1
            return self.latestRequest
        }
        return await self.run { converter -> [TypoProposal]? in
            // Work that queued up behind a running correction is dropped instead of computed late.
            guard self.isLatest(request), FileManager.default.fileExists(atPath: modelURL.path) else {
                return nil
            }
            var composingText = ComposingText()
            composingText.insertAtCursorPosition(letters, inputStyle: Self.inputStyle)
            let candidates = converter.experimentalRequestTypoCorrection(
                leftSideContext: leftContext,
                composingText: composingText,
                options: self.options(leftContext: leftContext, modelURL: modelURL),
                inputStyle: Self.inputStyle,
                config: ExperimentalTypoCorrectionConfig(languageModel: .zenz, beamSize: Self.beamSize, topK: Self.topK)
            )
            return candidates.map { TypoProposal(correctedInput: $0.correctedInput, score: $0.score) }
        }
    }

    func convert(_ composingText: ComposingText, leftContext: String, modelURL: URL) async -> Candidate? {
        await self.run { converter in
            let results = converter.requestCandidates(composingText, options: self.options(leftContext: leftContext, modelURL: modelURL))
            converter.stopComposition()
            let length = composingText.convertTarget.count
            return results.mainResults.first { $0.rubyCount == length }
        }
    }

    func release() {
        self.queue.async {
            self.converter = nil
        }
    }
}
