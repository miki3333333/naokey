import AzooKeyUtils
import SwiftUI

/// Speed and memory of typo repair as measured inside the keyboard. Shows numbers only.
struct TypoDiagnosticsView: View {
    @State private var selectedModel = TypoDiagnostics.selectedModel
    @State private var timings: [TypoModel: TypoDiagnostics.Timing] = [:]
    @State private var memory: TypoDiagnostics.Memory?

    var body: some View {
        Form {
            Section {
                Picker("モデル", selection: $selectedModel) {
                    Text("small").tag(TypoModel.small)
                    Text("xsmall").tag(TypoModel.xsmall)
                }
                .pickerStyle(.segmented)
                LabeledContent("使用中のモデル", value: selectedModel.rawValue)
            } header: {
                Text("打ち間違い訂正のモデル")
            } footer: {
                Text("small は直す力が高く、xsmall は軽くて速いモデルです。切り替えは次の訂正から効きます。")
            }

            ForEach(TypoModel.allCases, id: \.self) { model in
                Section("\(model.rawValue) の訂正時間") {
                    if let timing = timings[model] {
                        LabeledContent("前回", value: "\(timing.lastMilliseconds) ミリ秒")
                        LabeledContent("最も遅かった回", value: "\(timing.slowestMilliseconds) ミリ秒")
                        LabeledContent("訂正を実行した回数", value: "\(timing.count) 回")
                    } else {
                        Text("まだ記録がありません")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                if let memory {
                    LabeledContent("前回の測定", value: Self.megabytes(memory.footprint))
                    LabeledContent("最大", value: Self.megabytes(memory.peak))
                } else {
                    Text("まだ記録がありません")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("キーボードのメモリ使用量")
            } footer: {
                Text("記録するには、設定アプリでこのキーボードの「フルアクセスを許可」をオンにしてください。記録するのは数値とモデル名だけで、入力した文字は保存しません。")
            }

            Section {
                Button("表示を更新") {
                    reload()
                }
                Button("記録を消す", role: .destructive) {
                    TypoDiagnostics.reset()
                    reload()
                }
            }
        }
        .navigationTitle("打ち間違い訂正の診断")
        .onAppear {
            reload()
        }
        .onChange(of: selectedModel) { _, newValue in
            TypoDiagnostics.selectedModel = newValue
        }
    }

    private func reload() {
        selectedModel = TypoDiagnostics.selectedModel
        timings = Dictionary(uniqueKeysWithValues: TypoModel.allCases.compactMap { model in
            TypoDiagnostics.timing(for: model).map { (model, $0) }
        })
        memory = TypoDiagnostics.memory
    }

    private static func megabytes(_ bytes: Int) -> String {
        String(format: "%.1f MB", Double(bytes) / 1_048_576)
    }
}
