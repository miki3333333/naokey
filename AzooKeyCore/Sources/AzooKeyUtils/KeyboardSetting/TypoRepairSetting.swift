import Foundation
import SwiftUI

public struct EnableTypoRepair: BoolKeyboardSettingKey {
    public static let title: LocalizedStringKey = "打ち間違いを直す"
    public static let explanation: LocalizedStringKey = "日本語ローマ字入力で、隣のキーの打ち間違いなどを入力の切れ目に直します。端末内のモデルで処理します。"
    public static let defaultValue = true
    public static let key: String = "naokey.typo.enabled"
}

public extension KeyboardSettingKey where Self == EnableTypoRepair {
    static var enableTypoRepair: Self { .init() }
}
