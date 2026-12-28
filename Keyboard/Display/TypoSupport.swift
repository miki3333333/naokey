import AzooKeyUtils
@preconcurrency import Darwin
import os
import UIKit

/// Whether a word is correctly spelled English, so that typo repair leaves it alone.
@MainActor
struct EnglishWordChecker {
    private let checker = UITextChecker()
    private let language = UITextChecker.availableLanguages.first { $0 == "en_US" || $0 == "en" }

    func isEnglishWord(_ word: String) -> Bool {
        guard let language else {
            return false
        }
        let range = NSRange(location: 0, length: word.utf16.count)
        return self.checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false, language: language).location == NSNotFound
    }
}

/// The memory limit of a keyboard extension is small; going over it closes the keyboard.
enum TypoMemory {
    /// Below this much room a correction is not started.
    static let requiredHeadroom = 20 * 1024 * 1024

    static func allowsCorrection() -> Bool {
        let available = os_proc_available_memory()
        // 0 means unknown, which is what the simulator reports.
        return available == 0 || available >= requiredHeadroom
    }

    static func footprint() -> TypoDiagnostics.Memory? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            return nil
        }
        return .init(footprint: Int(info.phys_footprint), peak: Int(info.ledger_phys_footprint_peak))
    }
}
