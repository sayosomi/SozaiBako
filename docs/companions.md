# 付属ファイルとゴミ箱の実装ガイド

[作業順と前提](../docs/roadmap.md#付属ファイルとゴミ箱) ／ [管理仕様](../docs/spec.md#本体と付属ファイル) ／ [操作仕様](../docs/interaction.md#一覧で再生して渡す) ／ [開発手順](../AGENTS.md)

Dot で実装するときは [採用したモック](https://github.com/sayosomi/SozaiBako/tree/2449ca73eed33c813cbb1043a8a35671d3c397cb/docs/mockups) の `companions.html` を参照する。[PR #116](https://github.com/sayosomi/SozaiBako/pull/116) まで反映した版で、基準コミットは `2449ca73eed33c813cbb1043a8a35671d3c397cb`。古い `compact.html` は見た目だけの見本。実装ブランチは最新の `main` から作る。

## モックの開き方

GitHub のファイル画面ではソースを読める。操作を試すには、リポジトリ内の **5 ファイルを同じディレクトリに置いたまま**、`docs/mockups/companions.html` をブラウザで開く。追加パッケージや実素材は不要。Mac ではリポジトリ直下から次のコマンドで開ける。

```sh
open docs/mockups/companions.html
```

右上の矢印で通常・コンパクトを切り替える。直接開く場合は [音声](../docs/mockups/companions.html#audio) ／ [コンパクト](../docs/mockups/companions.html?compact) ／ [撮影映像](../docs/mockups/companions.html#footage) ／ [作品](../docs/mockups/companions.html#works)。各例はリセット直後から試す。

| 採用版のファイル | ブラウザを使えない環境で読む箇所 |
| --- | --- |
| [companions.html](https://github.com/sayosomi/SozaiBako/blob/2449ca73eed33c813cbb1043a8a35671d3c397cb/docs/mockups/companions.html) | タブ、一覧、下部の操作欄、詳細、メニュー、確認ダイアログの配置 |
| [companions.css](https://github.com/sayosomi/SozaiBako/blob/2449ca73eed33c813cbb1043a8a35671d3c397cb/docs/mockups/companions.css) | 選択色、レイアウト、コンパクト表示、ドラッグ中の表示 |
| [companions.js](https://github.com/sayosomi/SozaiBako/blob/2449ca73eed33c813cbb1043a8a35671d3c397cb/docs/mockups/companions.js) | `samples` の架空データ、検索、詳細、版選択、移動対象と復元 |
| [companion-actions.js](https://github.com/sayosomi/SozaiBako/blob/2449ca73eed33c813cbb1043a8a35671d3c397cb/docs/mockups/companion-actions.js) | `preview`、`renderHandles`、`beginGesture`、`openMenu`、`contextClick` |
| [art.js](https://github.com/sayosomi/SozaiBako/blob/2449ca73eed33c813cbb1043a8a35671d3c397cb/docs/mockups/art.js) | 架空のサムネイルと波形 |

## 一覧の操作

| 操作 | 確認する結果 | Issue |
| --- | --- | --- |
| コンパクトで音声行や動画をクリック | 一覧で再生し、再クリックで一時停止・再開。詳細は情報ボタン、⌘I、右クリックから開く | [#115](https://github.com/sayosomi/SozaiBako/issues/115) |
| 「複数選択」を押し、音声の 2 行目を追加 | チェックが 2 件。再生せず「本体 2」「付属込み 6」。詳細から個別に外せる | [#119](https://github.com/sayosomi/SozaiBako/issues/119) |
| 行・サムネイルや下部の「本体」をドラッグ | 本体だけを直接渡す。表示中の選択内からは選択分、選択外からはその 1 件だけ。ドラッグ後の誤再生なし | [#105](https://github.com/sayosomi/SozaiBako/issues/105) |
| 「付属込み」をドラッグ、またはクリック | ドラッグなら確認画面を挟まず一式を渡す。クリックなら内訳を表示。詳細では 1 ファイルだけ渡せる | [#105](https://github.com/sayosomi/SozaiBako/issues/105)・[#111](https://github.com/sayosomi/SozaiBako/issues/111) |
| 行を右クリック、または下部の「…」 | Finder 表示、既定／別のアプリ、詳細、情報・関連の編集、セリフのコピー、ゴミ箱など対象に適した項目を選べる | [#114](https://github.com/sayosomi/SozaiBako/issues/114) |
| 詳細の TXT・LAB・XML・DRT を右クリック | 指定したファイルだけを Finder で表示、またはアプリで開く。付属だけの削除は行わない | [#114](https://github.com/sayosomi/SozaiBako/issues/114) |

## 音声

- [#100](https://github.com/sayosomi/SozaiBako/issues/100)・[#101](https://github.com/sayosomi/SozaiBako/issues/101)　先頭の WAV は TXT と LAB が付いても 1 件。一覧には本文の先頭、詳細には 2 行の全文を表示する。「セリフをコピー」は改行を保つ。関連を外しても原本は残す。
- [#102](https://github.com/sayosomi/SozaiBako/issues/102)　`speech:島へ` は 1 件。2 行目も検索対象。`has:txt -has:lab` は 2 件。
- [#104](https://github.com/sayosomi/SozaiBako/issues/104)　「取り込み」のチェックで実ファイル数は 3 と 1 に切り替わる。増える音声はどちらも 1 件。

## 撮影映像

[#103](https://github.com/sayosomi/SozaiBako/issues/103)　A001 は M01 付き、A002 は同名の XML。A003 は候補が 2 つあり、関連を決めるまでは付属込みの受け渡しとゴミ箱への移動を保留する。A004 は動画だけで扱える。

## 作品

[#111](https://github.com/sayosomi/SozaiBako/issues/111)　「灯台のある島へ」の本編とショート版を切り替える。完成動画と完成版 DRT の 2 ファイルが一緒に切り替わる。作品共通の字幕やサムネイルは版の組に入れない。2 作目は要確認、3 作目は動画のみ。[既存の書き出し検出と手動指定](../docs/resolve.md#完成動画と-drt-を一緒に扱う)を使う。

## 検索と絞り込み

[#120](https://github.com/sayosomi/SozaiBako/issues/120)　撮影映像で `A001M01.XML` を検索すると対応する MP4 が 1 本だけ出る。初期状態の `has:xml` は 4 本、作品の `has:drt` は 4 作品。

[#121](https://github.com/sayosomi/SozaiBako/issues/121)　通常は左パネル、コンパクトでは検索欄横の絞り込みを開く。音声 8 件のうち TXT あり 6 件、LAB あり 5 件、付属なし 1 件。TXT と LAB の両方が付いた音声はそれぞれの条件に入るため、件数は合算しない。撮影映像の「XML あり／付属なし／要確認」は 4／1／1 本。A003 の XML を 1 つ選ぶと 5／1／0 本になる。

## ゴミ箱と復元

- [#106](https://github.com/sayosomi/SozaiBako/issues/106)・[#107](https://github.com/sayosomi/SozaiBako/issues/107)　先頭の音声は 3 ファイルで使用中の警告付き。撮影映像の A001 は 2 ファイル。初期選択は「キャンセル」。確定時に対象が変わっていたら止め、完全削除に切り替えない。
- [#108](https://github.com/sayosomi/SozaiBako/issues/108)　最初の作品の「選択中の版」は 2 ファイル。「作品全体」は 2 版の 4 ファイルと共通の 2 ファイルで計 6。使用素材やプロジェクトは対象外。
- [#122](https://github.com/sayosomi/SozaiBako/issues/122)　移動を確定したら直前の 1 回分を戻す。実際に移動したファイルだけが対象。原本の同一性と復元先を確認し、上書きしない。Finder で手動復元した場合も記録を引き継ぐ。

## モックと本体の違い

モックの読み上げ、作図した動画、ドロップ先の枠、アプリ候補、リセットは見本用。本体では選択した原本、実際のファイル URL、macOS の関連付け・ゴミ箱を使う。試験はテスト用台帳と自作サンプルで行う。モックのコピー操作は実際のクリップボードを更新する。

既存の検索式・編集画面・履歴と原本保護を維持する。未接続、権限不足、共有、部分失敗、復元先の衝突などは各 Issue の完了条件で確認する。見本を動かした結果と、本体で行ったテストや Finder・Resolve の実機確認を分けて PR に残す。
