# Day 11 — S2 を GKE から Kafka 経由で流し、exactly-once で書く

- 目安日: 2026-12-19(土) / 第3週 / 約5h
- 系統: A(第1部)・C(第3部)
- 次の関門: 関門2(2026-12-23)まで今日を含めて4作業日

## 今日のゴール

GKE 上の S2 生成器が鍵なしで Kafka に書き、Dataflow が S1 と S2 を読んで、集計を Storage Write API の exactly-once で BigQuery に書く。

## 作業

### 準備
- [ ] Kafka クラスタを apply で戻し、GKE のノードを1台以上にする

### 系統A: P8 GKE 上のワークロード(S2 生成器)(参照: ../../part1-platform/05-gke-cluster-workloads.md)
- [ ] P8-R* k8s/generator-s2/ に S2 生成器の Deployment を書き、専用の名前空間で動かす
- [ ] Kubernetes サービスアカウントを Workload Identity 連携で GCP のサービスアカウントに結び付け、Kafka へ鍵なしで認証する(D3 の要件)

### 系統C: D7 S2 の読み込み(参照: ../../part3-data/02-stream-processing.md)
- [ ] D7-R* パイプラインに Kafka からの S2 読み込みを足す

### 系統C: D12 書き込み(BigQuery)(参照: ../../part3-data/02-stream-processing.md)
- [ ] D12-R* 集計の書き込みを Storage Write API の exactly-once モードにする
- [ ] S2 の推論トレースの集計(テナント別の件数、初回トークンまでの時間)を書くテーブルを作る
- [ ] S2 についても生成器の正解と `compare_truth` で比べる

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| k8s/generator-s2/ | 名前空間、Deployment、KSA |
| GCP サービスアカウント sa-generator-s2 | Kafka への書き込み |
| pipelines/stream/ の Kafka 入力と BigQuery 書き込み | Storage Write API |

## 完了条件

- [ ] Pod にサービスアカウント鍵のファイルや環境変数がないこと(`kubectl exec ... env`)
- [ ] S1 と S2 の集計が、重複と遅延を注入した状態で正解と一致する

## 終了時の片付け

- Dataflow をドレインする
- Kafka クラスタを破棄し、GKE のノードを0台にする

## 詰まったとき

- Kafka の認証で止まったら、系統B の N8(Datastream の接続方式、Day 12 の作業)の選択肢の調査を進める
