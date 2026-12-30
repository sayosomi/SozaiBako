# 実装の順番

[仕様書](../README.md) ／ [開発手順](../AGENTS.md) ／ [進捗を見る](https://github.com/sayosomi/sozai-cho/milestones)

[使い方と更新](guide.md) ／ [実機確認と性能測定](verification.md)

小さな変更を 1 件ずつ試す。下の各行は GitHub のマイルストーンに対応する。現在の状態と完了条件は各 Issue に集約する。

| 区切り | 試せるようになること | Issue |
| --- | --- | --- |
| [準備｜開発手順とモックの保全](https://github.com/sayosomi/sozai-cho/milestone/1) | 1件ずつPRをレビューし、元画像に依存しない画面見本を保存する。 | #1 〜 #2 |
| [Phase 0｜技術検証](https://github.com/sayosomi/sozai-cho/milestone/2) | DRT、Resolveへの受け渡し、ホットキーとプレビュー負荷を小さな実験で確認する。 | #3 〜 #6 |
| [v0.1｜基盤と編集中の素材検索](https://github.com/sayosomi/sozai-cho/milestone/3) | Phase 1・2。1画面で素材を見て聴いて、複数の元ファイルをResolveへ渡せる最初の実用版。 | #7 〜 #18 |
| [v0.2｜取り込みと整理](https://github.com/sayosomi/sozai-cho/milestone/4) | 1か所に置いた素材を登録し、配布元やメモをまとめて管理する。 | #19 〜 #22 |
| [v0.3｜撮影映像](https://github.com/sayosomi/sozai-cho/milestone/5) | 短いテイクを撮影日と複数場面で見比べ、まとめて選べる。 | #23 〜 #25 |
| [v0.4｜完成作品とDRT](https://github.com/sayosomi/sozai-cho/milestone/6) | 過去作は手動、新作は完成動画とDRTから版ごとに使用履歴を記録する。 | #26 〜 #31 |
| [v0.5｜利用条件と投稿記録](https://github.com/sayosomi/sozai-cho/milestone/7) | YouTube、ニコニコ、X向けの確認と実際の投稿記録を残せる。 | #32 〜 #35 |
| [v1.0｜保全と仕上げ](https://github.com/sayosomi/sozai-cho/milestone/8) | 実データを守りながら、移行・復旧・日常操作を一通り検証する。 | #36 〜 #38 |

## v1.3 の入力補助

[候補と複数編集](https://github.com/sayosomi/sozai-cho/issues/83) → [タグを再利用](https://github.com/sayosomi/sozai-cho/issues/84) → [出典・日付・メモ](https://github.com/sayosomi/sozai-cho/issues/85) → [登録待ち](https://github.com/sayosomi/sozai-cho/issues/86) → [まとめて登録](https://github.com/sayosomi/sozai-cho/issues/87) → [見本の保存と配布検証](https://github.com/sayosomi/sozai-cho/issues/88)

## 付属ファイルとゴミ箱

[仕様の整理 #99](https://github.com/sayosomi/SozaiBako/issues/99) ／ [管理仕様](spec.md#本体と付属ファイル) ／ [操作仕様](interaction.md#セリフと付属ファイル) ／ [ゴミ箱に入れる範囲](spec.md#ゴミ箱に入れる)

[操作見本 #110](https://github.com/sayosomi/SozaiBako/issues/110) で [音声](mockups/companions.html)・[コンパクト](mockups/companions.html?compact)・[撮影映像](mockups/companions.html#footage)・[作品](mockups/companions.html#works) を試せる。実装は上から 1 件ずつ進める。実機待ちがあれば、前提を満たす次の行に進む。

| Issue | 試せるようになること | 前提 |
| --- | --- | --- |
| [#100](https://github.com/sayosomi/SozaiBako/issues/100) | WAV と同名の TXT・LAB を 1 件にまとめ、誤った関連を外せる | #99 |
| [#101](https://github.com/sayosomi/SozaiBako/issues/101) | セリフの冒頭と付属の印を見て、詳細から全文をコピーできる | #100 |
| [#102](https://github.com/sayosomi/SozaiBako/issues/102) | セリフ全文と TXT・LAB の有無で検索できる | #101 |
| [#103](https://github.com/sayosomi/SozaiBako/issues/103) | 撮影した MP4 と同名または M01 付きの XML を 1 テイクとして扱える | #100 |
| [#104](https://github.com/sayosomi/SozaiBako/issues/104) | WAV の取り込みで付属も一緒にコピーできる | #100 |
| [#115](https://github.com/sayosomi/SozaiBako/issues/115) | コンパクト表示で一覧から離れずにクリックで再生できる | [操作見本 #113](https://github.com/sayosomi/SozaiBako/issues/113) |
| [#119](https://github.com/sayosomi/SozaiBako/issues/119) | 「複数選択」で再生せずにチェックを付け外しできる | #115 |
| [#105](https://github.com/sayosomi/SozaiBako/issues/105) | 本体だけ、付属込み、付属単体を選んでドラッグできる | #100・#103 |
| [#111](https://github.com/sayosomi/SozaiBako/issues/111) | 選択中の版の完成動画と DRT を一組で確認して渡せる | #105 |
| [#120](https://github.com/sayosomi/SozaiBako/issues/120) | 付属ファイル名と XML・DRT の有無で本体を検索できる | #102・#103・#111 |
| [#121](https://github.com/sayosomi/SozaiBako/issues/121) | 付属の種類・有無・要確認で絞り込める | #120 |
| [#106](https://github.com/sayosomi/SozaiBako/issues/106) | 全画面で使うゴミ箱への移動処理と、失敗時の挙動を検証できる | #100・#103 |
| [#107](https://github.com/sayosomi/SozaiBako/issues/107) | 素材と撮影映像を付属ごとゴミ箱に入れ、元に戻して履歴を確認できる | #106 |
| [#108](https://github.com/sayosomi/SozaiBako/issues/108) | 作品でも版・作品全体・未登録の動画を選んでゴミ箱に入れられる | #106・#107・#111 |
| [#122](https://github.com/sayosomi/SozaiBako/issues/122) | 直前に移動した本体と付属をまとめて戻せる | #107・#108 |
| [#114](https://github.com/sayosomi/SozaiBako/issues/114) | 右クリックから Finder で表示、アプリで開く、詳細・編集、ゴミ箱への移動を選べる | #107・#108 |

## 先に確かめること

- [DRT の調査](https://github.com/sayosomi/sozai-cho/issues/3)は、どの情報が得られるかを確かめる。作品への自動登録は v0.4 で実装する。
- [ドラッグ](https://github.com/sayosomi/sozai-cho/issues/4) と [ホットキー](https://github.com/sayosomi/sozai-cho/issues/5) は、実ファイルとフォーカスの動きを小さな見本で試してから本体に組み込む。
- v0.1 は #7 〜 #10 で基盤を作り、#11 〜 #18 で素材を探して渡せるようにする。初期から原本の保護と復旧を考慮し、v1.0 で移行を含む一連の動作を確認する。
