@testable import KeyboardExtensionUtils
import XCTest

final class TypoRepairPolicyTests: XCTestCase {
    private typealias Plan = TypoRepairPolicy.Plan

    private func plan(_ letters: String, from start: Int = 0, english: Set<String> = []) -> Plan? {
        TypoRepairPolicy.plan(typed: letters.map { $0 }, from: start, isEnglishWord: english.contains)
    }

    func test_lettersLeftInsideTheInputAreRepairedAtOnce() {
        XCTAssertEqual(plan("iikanjkni"), .repairNow(range: 0 ..< 9, letters: "iikanjkni"))
        XCTAssertEqual(plan("wazsto"), .repairNow(range: 0 ..< 6, letters: "wazsto"))
    }

    func test_lettersOnlyAtTheEndWaitForConversionOrCommit() {
        XCTAssertEqual(plan("tp"), .repairOnCommit(range: 0 ..< 2, letters: "tp"))
        XCTAssertEqual(plan("kyouk"), .repairOnCommit(range: 0 ..< 5, letters: "kyouk"))
        XCTAssertEqual(plan("konnnitiwash"), .repairOnCommit(range: 0 ..< 12, letters: "konnnitiwash"))
    }

    func test_trailingLettersAreKeptOutOfAnImmediateRepair() {
        XCTAssertEqual(plan("wazstok"), .repairNow(range: 0 ..< 6, letters: "wazsto"))
    }

    func test_inputThatReadsAsKanaOnlyGetsASuggestion() {
        XCTAssertEqual(plan("bimyoikana"), .suggest(range: 0 ..< 10, letters: "bimyoikana"))
        XCTAssertEqual(plan("ki-bo-fo"), .suggest(range: 0 ..< 8, letters: "ki-bo-fo"))
        XCTAssertEqual(plan("tatte"), .suggest(range: 0 ..< 5, letters: "tatte"))
    }

    func test_theLongVowelKeyIsTheHyphenOfRomaji() {
        XCTAssertEqual(TypoRepairPolicy.romajiCharacter("ー"), "-")
        XCTAssertEqual(TypoRepairPolicy.keyboardCharacter("-"), "ー")
        XCTAssertEqual(TypoRepairPolicy.kana("ki-bo-do"), "きーぼーど")
    }

    func test_shortReadableInputAndASingleNAreLeftAlone() {
        XCTAssertNil(plan("kyo"))
        XCTAssertNil(plan("hon"))
    }

    func test_protectedWordsAlone() {
        for letters in ["pc", "ok", "line", "wifi", "tv", "cd", "dvd", "dm", "kg", "cm", "km"] {
            XCTAssertNil(plan(letters), letters)
        }
    }

    func test_protectedWordsInsideASentence() {
        for letters in [
            "pcwotukau", "pcgakowareta", "kyouhaokdesu", "sorehaoknanode",
            "linedeokuru", "atodelinesimasu", "ienowifiga", "wifinipasuwa-do"
        ] {
            XCTAssertNil(plan(letters), letters)
        }
    }

    func test_japaneseThatMerelyContainsSuchLettersIsNotProtected() {
        XCTAssertFalse(TypoRepairPolicy.isProtected("okane", isEnglishWord: { _ in false }))
        XCTAssertFalse(TypoRepairPolicy.isProtected("iikanjkni", isEnglishWord: { _ in false }))
    }

    func test_englishWordsCapitalsAndLaughterAreProtected() {
        XCTAssertNil(plan("meeting", english: ["meeting"]))
        XCTAssertNil(plan("PCwotukau"))
        XCTAssertNil(plan("www"))
        XCTAssertNil(plan("sorenaw"))
    }

    func test_segmentsAreSeparatedByAnythingThatIsNotRomaji() {
        let typed: [Character?] = ["t", "p", "、", "k", "y", "o", "u"]
        XCTAssertEqual(
            TypoRepairPolicy.plan(typed: typed, from: 0, isEnglishWord: { _ in false }),
            .repairNow(range: 0 ..< 2, letters: "tp")
        )
        XCTAssertEqual(
            TypoRepairPolicy.plan(typed: [nil, nil, "t", "p"], from: 0, isEnglishWord: { _ in false }),
            .repairOnCommit(range: 2 ..< 4, letters: "tp")
        )
    }

    func test_settledElementsAreNotLookedAtAgain() {
        XCTAssertNil(plan("wazsto", from: 6))
    }

    func test_chooseRejectsProposalsThatAreNotARepair() {
        let plan = Plan.repairNow(range: 0 ..< 6, letters: "wazsto")
        let proposals = [
            TypoProposal(correctedInput: "wazsto", score: -1),
            TypoProposal(correctedInput: "wazskto", score: -2),
            TypoProposal(correctedInput: "wa", score: -3),
            TypoProposal(correctedInput: "wazato", score: -4)
        ]
        XCTAssertEqual(TypoRepairPolicy.choose(proposals, for: plan), "wazato")
        XCTAssertNil(TypoRepairPolicy.choose([], for: plan))
    }

    func test_suggestionNeedsToOutrankTheTypedInput() {
        let plan = Plan.suggest(range: 0 ..< 10, letters: "bimyoikana")
        let typed = TypoProposal(correctedInput: "bimyoikana", score: -22.1)
        XCTAssertEqual(
            TypoRepairPolicy.choose([typed, TypoProposal(correctedInput: "bimyoukana", score: -18.7)], for: plan),
            "bimyoukana"
        )
        XCTAssertNil(TypoRepairPolicy.choose([typed, TypoProposal(correctedInput: "bimyoukana", score: -30)], for: plan))
    }
}
