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

## 先に確かめること

- [DRT の調査](https://github.com/sayosomi/sozai-cho/issues/3)は、どの情報が得られるかを確かめる。作品への自動登録は v0.4 で実装する。
- [ドラッグ](https://github.com/sayosomi/sozai-cho/issues/4) と [ホットキー](https://github.com/sayosomi/sozai-cho/issues/5) は、実ファイルとフォーカスの動きを小さな見本で試してから本体に組み込む。
- v0.1 は #7 〜 #10 で基盤を作り、#11 〜 #18 で素材を探して渡せるようにする。初期から原本の保護と復旧を考慮し、v1.0 で移行を含む一連の動作を確認する。
