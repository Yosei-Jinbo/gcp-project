# Day 14 — 関門2: 閉域で全取り込みが通る

- 目安日: 2026-12-23(水) / 第3週 / 約5h
- 系統: C(第3部)・B(第2部)
- 次の関門: 関門2(2026-12-23)当日

## 今日のゴール

S1 は VPN 経由、S2 は Kafka 経由、S3 は Datastream 経由で届き、Dataflow の集計が正解と一致する。フローの最新状態が Bigtable に、不正レコードがデッドレタートピックに入る。

## 作業

### 準備
- [ ] VPN、Kafka、Cloud SQL、Datastream、GKE のノードを apply で戻す

### 系統C: D12 書き込み(Bigtable とデッドレター)(参照: ../../part3-data/02-stream-processing.md)
- [ ] D12-R* data-lake に1ノードの Bigtable を作り、フローごとの最新状態を書く(行キーは仮。D18 で設計し直す)
- [ ] 不正レコードをデッドレタートピックへ送る分岐を入れる(再処理ワーカーは Day 19 以降)

### 系統B: N13 経路の証明(一部)(参照: ../../part2-network/07-flowlogs-connectivity-tests.md)
- [ ] N13-R* 接続テストを Terraform(`google_network_management_connectivity_test`)で定義し、N3(擬似オンプレ → net-host)と N4(擬似オンプレ → VIP)の経路を確認する

### 関門2の確認
- [ ] 3つの取り込みを同時に流し、S1 と S2 の集計を `compare_truth` で全行比較する
- [ ] docs/evidence/gate2/ に、接続テストの結果、件数の一致、正解比較の出力を保存する

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| infra/data/bigtable.tf | 1ノードのインスタンス、テーブル |
| pipelines/stream/ のデッドレター分岐 | 不正レコード |
| infra/network/connectivity-tests.tf | N3、N4 の接続テスト |
| docs/evidence/gate2/ | 関門2の証拠 |

## 完了条件

- [ ] `cbt read` でフローの最新状態が読める
- [ ] 注入した不正レコードの件数とデッドレタートピックの件数が一致する
- [ ] 接続テストの結果が REACHABLE

## 終了時の片付け

- Dataflow をドレインする。Bigtable、Kafka、HA VPN を破棄する。Cloud SQL を停止し、Datastream を一時停止する。GKE のノードを0台にする
- 設計判断のメモ: Pub/Sub と Kafka の使い分け、exactly-once と at-least-once の使い分け(../../part3-data/08-design-decisions.md)

## 詰まったとき

- 集計の不一致が解けないときは、関門の確認を S1 だけで先に済ませ、S2 の差分調査は Day 15 の空き時間に回す
