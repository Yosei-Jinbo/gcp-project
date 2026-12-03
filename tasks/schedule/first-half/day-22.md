# Day 22 — 日次 DAG の完成、ダッシュボード、異常検知、再処理ワーカーの自動スケール

- 目安日: 2027-01-03(日) / 第5週 / 約5h
- 系統: C(第3部)・A(第1部)
- 次の関門: 関門3(2027-01-06)まで今日を含めて4作業日

## 今日のゴール

品質スキャンが失敗すると日次 DAG の下流が止まり、mart が更新されない。Data Studio でマート (a)(b)(c) が見える。BigQuery ML の時系列モデルが注入したバーストを拾う。再処理ワーカーが Pub/Sub の未配信数で増減する。

## 作業

### 系統C: D22 日次ワークフロー(完成)(参照: ../../part3-data/04-transform-orchestration.md)
- [ ] D22-R* 品質スキャンの結果を待って判定するタスクを入れ、失敗時に Dataform と通知の前で止める
- [ ] 不正レコードを入れた日で DAG を実行し、mart が更新されないことを確かめる。DAG の実行記録を証拠に残す

### 系統C: D24 ダッシュボード / D25 異常検知(参照: ../../part3-data/05-serving-consumption.md)
- [ ] D24-R* Data Studio でマート (a)(b)(c) のレポートを作る。BI Engine の予約が要るかを、クエリの応答とデータ量から判断してメモする
- [ ] D25-R* BigQuery ML の時系列モデル(ARIMA_PLUS など)で輻輳指標を学習し、ML.DETECT_ANOMALIES の結果を生成器の注入区間と突き合わせる

### 系統A: P9 自動スケール(参照: ../../part1-platform/05-gke-cluster-workloads.md)
- [ ] P9-R* Custom Metrics Stackdriver Adapter(外部メトリクス)を入れ、再処理ワーカーの HPA を `pubsub.googleapis.com|subscription|num_undelivered_messages` で増減させる
- [ ] 不正レコードをまとめて流し、Pod 数が増えて減ることを確かめる

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| dags/daily.py | 品質判定と停止 |
| Data Studio レポート | マート (a)(b)(c) |
| dataform/ または sql/ の BQML 定義 | 時系列モデルと異常検知 |
| k8s/reprocess-worker/hpa.yaml | 外部メトリクスの HPA |

## 完了条件

- [ ] 品質スキャン失敗の日、Dataform のタスクが upstream_failed か skipped になる
- [ ] 異常検知の結果が注入区間を含む
- [ ] `kubectl get hpa` でレプリカ数が増減した記録が残る

## 終了時の片付け

- Airflow の環境を破棄する(DAG はリポジトリに残る)
- GKE のノードを0台にする

## 詰まったとき

- 外部メトリクスで止まったら、系統C のガバナンス(Day 23 の作業)のポリシータグの分類を先に作る
