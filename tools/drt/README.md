# DRT 調査用ツール

既知の書き出しでトラック状態の仮説を検証するための小さな実験。アプリや台帳には組み込まない。比較結果と限界は [Resolve の仕様メモ](../../docs/resolve.md) に記載。

Python 3.10 以上の標準ライブラリを使う。リポジトリ直下で自作のサンプルを使ったテストを実行できる。

```sh
python3 -B -m unittest discover -s tools/drt -v
```

手元で書き出した DRT の場所を指定する。同じタイムラインを xmeml として書き出してあれば `--xml` で比較できる。ファイルの入ったフォルダは Git の外に置く。

```sh
python3 -B tools/drt/probe.py "$DRT"
python3 -B tools/drt/probe.py "$DRT" --xml "$XML"
```

- ZIP 内から直下の `SeqContainer/*.xml` を 1 件だけメモリに読み込む。比較用 XML も含めて 1 件 32 MiB まで。展開先の作成、参照先の読み込み、書き込みは行わない。
- `tracks` と `clips` は状態別の件数。`candidate` は有効候補、`disabled` は無効候補、`unknown` は判定保留。`without_path` は絶対パスが取れない項目の内数。ゼロの内訳は省略する。
- `distinct_paths` は全状態を通した異なる絶対パス数。Unicode を NFC に揃え、同名別フォルダは分ける。`repeat_references` は 2 回目以降の出現数。`candidate_paths` は有効候補に 1 回以上登場した異なるパス数。
- `all_path_differences` と `candidate_path_differences` は、全体と有効候補で片方だけにあるパス数。差がゼロでもパスなし、判定保留、重なり、書き出し範囲までは照合できない。
