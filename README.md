# naoKey

naoKey is an **unofficial modified version of [azooKey](https://github.com/azooKey/azooKey)**, a Japanese keyboard for iOS.
It is a personal build and is not affiliated with or endorsed by the azooKey project. Please do not report problems with it to azooKey.

naoKey は、iOS の日本語キーボード [azooKey](https://github.com/azooKey/azooKey) を改変した**非公式版**です。azooKey の開発元とは関係がありません。不具合があっても azooKey の開発元へは連絡しないでください。

かな漢字変換、辞書、キーボードの大部分は azooKey と [AzooKeyKanaKanjiConverter](https://github.com/azooKey/AzooKeyKanaKanjiConverter)、モデルは [zenz](https://huggingface.co/Miwa-Keita)（いずれも Keita Miwa (ensan) さんと貢献者の皆さんの成果）です。

## azooKey から変えたところ

- ローマ字キーボード（日本語・英語）の最下段を「123・読点・長いスペース・句点・改行」にしました。`#+=` キーはこの2画面から外し、記号は 123 の画面から開きます。
- 数字・記号の画面から戻ると、元の言語の画面に戻ります。
- 日本語ローマ字入力の打ち間違いを、変換エンジンの実験的な訂正機能で直します（端末内で処理。設定でオフにできます）。
  - 途中にアルファベットが残った入力は、入力の切れ目に自動で直し、ひと押しで元に戻せます。
  - 末尾のアルファベットは、変換か確定のときに直します。
  - かなとして読める入力は打ったとおりを第一候補に残し、直した読みを次の候補に出します。
  - `pc`、`ok`、`line`、`wifi` などの意図して打った英字は直しません。
- 訂正にかかった時間とキーボードのメモリを見られる診断画面を足しました。記録するのは数値とモデル名だけです。
- アプリ名、バンドル ID、App Group を変えました。Associated Domains は外しました。

## ビルド

GitHub Actions（`.github/workflows/ci.yml`）が、テストを実行して**署名していない** `.ipa` を作り、成果物として保存します。App Store では配布していません。

`.ipa` はそのままでは入りません。自分の Apple ID で署名して入れる道具（Sideloadly など）が必要です。無料の Apple ID の署名は7日で切れるので、毎週入れ直します。

- キーボードの拡張機能を削除して署名する設定は使わないでください。
- 診断画面に数値を出すには、キーボードの「フルアクセスを許可」が必要です。
- 署名の道具が App Group の名前を変えても動くように作っていますが、設定がアプリからキーボードへ伝わるかは入れた端末で確かめてください。

手元でビルドする場合は、絵文字辞書のサブモジュールと、`scripts/model_checksums.sha256` に書かれた2つのモデルファイルが必要です。

アプリ側のテスト（`azooKeyTests`）は元の azooKey の CI では実行されていません。動かすために次の2点を変えています。

- 固定している変換器に無いメソッドを呼ぶ `DicdataStoreTests.swift` を削除しました。
- 変換器のリンク指定の漏れを、CI のテスト用の取得先だけ `scripts/link_ordered_collections.py` で補っています。
- `ResizingRect.swift` の大きさの比較を、テスト用ビルドでリンクできる書き方に変えています（判定は同じです）。
- 変換精度を調べる `ConverterTests` のうち6件は CI で実行していません。理由は `.github/workflows/ci.yml` に書いています。

## ライセンス

MIT License です。元の著作権表示は [LICENSE](./LICENSE) のとおりです。

Copyright (c) 2020-2023 Keita Miwa (ensan).
