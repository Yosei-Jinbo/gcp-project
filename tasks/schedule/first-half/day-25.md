# Day 25 — 関門3: 無停止の入れ替えと前半必須要件の確認

- 目安日: 2027-01-06(水) / 第5週 / 約5h
- 系統: C(第3部)・B(第2部)・A(第1部)
- 次の関門: 関門3(2027-01-06)当日

## 今日のゴール

データを流したまま、互換性のある更新とドレインしてからの再起動の2通りでパイプラインを入れ替え、集計が正解と一致する。N3、N4、N7、N8 の接続テストの結果がそろう。前半の必須要件(P1〜P10、N1〜N13、D1〜D31)がすべて動いている。

## 作業

### 準備
- [ ] 全層を apply で戻し、生成器、Dataflow、Kafka、Cloud SQL、Datastream、Bigtable を動かす

### 系統C: D13 無停止の入れ替え(参照: ../../part3-data/02-stream-processing.md)
- [ ] D13-R* 互換性のある変更(例: 出力列のフォーマット)を `--update` と変換名の対応表で入れ替える
- [ ] 互換性のない変更を、ドレイン → 新ジョブ起動で入れ替える。ドレイン中も publish を続け、欠損と重複がないことを `compare_truth` で確かめる

### 系統B: N13 経路の証明(参照: ../../part2-network/07-flowlogs-connectivity-tests.md)
- [ ] N13-R* N7(利用者 VPC → PSC → 配信API)と N8(Datastream → Cloud SQL)の接続テストを追加し、N3、N4 と合わせて結果を保存する

### 関門3の確認
- [ ] 第1部〜第3部の必須要件を ../../acceptance/01-first-half.md の項目と突き合わせ、動いていないものを一覧にする
- [ ] docs/evidence/gate3/ に、VPC Service Controls の強制、レイクハウス、Dataform、ガバナンス、日次 DAG の証拠を置く
- [ ] 第1部〜第3部の「記録する設計判断」14件の ADR の下書きがそろっているかを確かめる(../../part1-platform/08-design-decisions.md、../../part2-network/09-design-decisions.md、../../part3-data/08-design-decisions.md)

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| docs/runbook.md の D13 手順 | 2通りの入れ替え手順 |
| infra/network/connectivity-tests.tf | N7、N8 を追加 |
| docs/evidence/gate3/ | 関門3の証拠 |

## 完了条件

- [ ] 2通りの入れ替えの前後で、集計の差分が0行
- [ ] 4経路の接続テストがすべて REACHABLE
- [ ] 必須要件で動いていないものが0件(残る場合は Day 26 以降の空きに割り当てる)

## 終了時の片付け

- Dataflow をドレイン。Kafka、Bigtable、HA VPN、NAT、PSC、ロードバランサを破棄。Cloud SQL を停止、Datastream を一時停止、GKE のノードを0台にする

## 詰まったとき

- 入れ替えで不一致が出たら、原因の切り分けを Day 26 の X2(Dataflow の実行構成)と合わせて行う
