# Day 17 — エンジン間の相互運用と BigQuery、Bigtable の物理設計

- 目安日: 2026-12-27(日) / 第4週 / 約5h
- 系統: C(第3部)
- 次の関門: 関門3(2027-01-06)まで今日を含めて9作業日

## 今日のゴール

同じ Iceberg テーブルを Spark と BigQuery の両方向で読み書きできる。raw、staging、mart の3データセットの物理設計と、Bigtable の行キーが決まっている。

## 作業

### 系統C: D16 エンジン間の相互運用(参照: ../../part3-data/03-lakehouse-batch.md)
- [ ] D16-R* Spark が書いた Iceberg テーブルを BigQuery から読む(BigLake テーブルとして参照)
- [ ] BigQuery が書いた Iceberg テーブル(BigQuery 管理の Iceberg テーブル)を Spark から読む
- [ ] 両方向の結果(件数と代表行)を docs/evidence/ に保存する

### 系統C: D17 BigQuery の物理設計(参照: ../../part3-data/03-lakehouse-batch.md)
- [ ] D17-R* raw、staging、mart の3データセットを作る(raw は既存を整理)
- [ ] 想定クエリを列挙し、各テーブルのパーティション列とクラスタ列を表で決める
- [ ] テーブルの有効期限、タイムトラベル期間、ストレージの課金モデル(論理 / 物理)をデータセットごとに決める

### 系統C: D18 Bigtable の設計(参照: ../../part3-data/03-lakehouse-batch.md)
- [ ] D18-R* 「あるテナントの直近N分のフロー」を範囲読み取りで返せる行キー(例: テナント#反転時刻#フロー)を設計する。書き込みの集中を避ける工夫を入れる
- [ ] 古いセルを消すガベージコレクションのポリシーを付け、Dataflow の書き込みを新しい行キーに直す

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| infra/data/bigquery.tf | 3データセット、テーブル定義、期限 |
| docs/bigquery-physical-design.md | 想定クエリとパーティション、クラスタの表 |
| docs/bigtable-rowkey.md | 行キーの設計 |
| pipelines/stream/ の Bigtable 書き込み | 新しい行キー |

## 完了条件

- [ ] 両方向の読み書きで件数が一致する
- [ ] `cbt read <table> prefix=<tenant>#` で直近のフローが時刻の新しい順に返る

## 終了時の片付け

- Bigtable を確認後に破棄する。Dataflow を動かした場合はドレインする

## 詰まったとき

- BigQuery 管理の Iceberg テーブルの作成で止まったら、Bigtable の行キー設計を先に終える
