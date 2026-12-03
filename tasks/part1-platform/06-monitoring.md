# 第1部 プラットフォーム基盤 / 監視

> 出典: gcp-project-all.md 第1部「必須要件」P10

## このセクションのゴール

Dataflow のデータ鮮度、Pub/Sub の滞留、BigQuery のスロット使用量を、Terraform で定義したダッシュボードとアラートで見られるようにする。全プロジェクトのログを seed の集約シンクに送る。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| P10 | 監視 | 必須 | 1.5h | 3(2027-01-06)。ログ集約シンクは関門2まで | P1、P2、D2、D7 |

## 前提

- seed、data-proc、data-lake で `monitoring.googleapis.com`、`logging.googleapis.com` が有効。
- 監視対象のリソース(Pub/Sub のサブスクリプション、Dataflow のジョブ)が少なくとも1つ動いている。

## P10 監視

- 区分: 必須
- 想定工数: 1.5h
- 関門: 3(2027-01-06)
- 依存: P1、P2、D2、D7

### 目的

データ基盤の詰まりを3か所(取り込みの滞留、処理の遅れ、クエリの資源)で見張る。X8 の鮮度の分解は、ここで集める指標を材料にする。ログを seed に集約し、S4(D5)と監査の土台にする。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/platform/monitoring/dashboards/data-platform.json | ダッシュボードの定義(JSON) |
| infra/platform/monitoring/dashboards.tf | ダッシュボードのリソース |
| infra/platform/monitoring/alerts.tf | アラートポリシーと通知チャネル |
| infra/bootstrap/log_sinks.tf | 組織レベルの集約シンクと、集約先(seed のログバケットか BigQuery) |

監視のスコープ: ダッシュボードとアラートを置くプロジェクトを1つ決め(例: platform か seed)、data-proc と data-lake を指標スコープに加える。

GCP 上に作るリソース:

| リソース | Terraform リソース名 |
| --- | --- |
| 指標スコープへのプロジェクト追加 | `google_monitoring_monitored_project` |
| ダッシュボード | `google_monitoring_dashboard` |
| アラートポリシー | `google_monitoring_alert_policy` |
| 通知チャネル(メール) | `google_monitoring_notification_channel` |
| 組織の集約シンク | `google_logging_organization_sink`(include_children = true) |
| 集約先のログバケット | `google_logging_project_bucket_config`(seed、location = asia-northeast1、保持期間、CMEK) |
| シンクの書き込み主体への権限 | `google_project_iam_member` か `google_logging_project_bucket_config` の書き込み許可 |

### 詳細要件

- [ ] P10-R1 ダッシュボードに次の指標を置く。
  - Dataflow のデータ鮮度: `dataflow.googleapis.com/job/data_watermark_age`、`dataflow.googleapis.com/job/system_lag`(ジョブ名ごと)
  - Pub/Sub の滞留: `pubsub.googleapis.com/subscription/num_undelivered_messages`、`pubsub.googleapis.com/subscription/oldest_unacked_message_age`(サブスクリプションごと。DLQ を含む)
  - BigQuery のスロット使用量: `bigquery.googleapis.com/slots/allocated_for_project`(オンデマンド)、予約を使う場合は `bigquery.googleapis.com/reservation/...` 系。足りなければ INFORMATION_SCHEMA.JOBS_TIMELINE を BigQuery 側で集計し、ダッシュボードには Monitoring の指標だけを置く
  - 追加(任意): Kafka のコンシューマラグ、Bigtable の CPU 使用率、GKE の Pod 再起動回数
- [ ] P10-R2 ダッシュボードはコンソールで作ってから JSON を書き出し、Terraform に取り込む。以降の変更はコードで行う。
- [ ] P10-R3 アラートを最低3つ作る: Dataflow のウォーターマーク遅延が許容遅延(10分)を超える、S1 のサブスクリプションの最古未確認メッセージが N 分を超える、DLQ の未配信数が0より大きい状態が続く。しきい値は D8 の許容遅延と D2 の保持期間から決め、根拠を alerts.tf のコメントに書く。
- [ ] P10-R4 アラートのドキュメント欄(`documentation.content`)に、最初に確認することと runbook の該当節へのリンクを書く。
- [ ] P10-R5 通知先はメールの通知チャネル1つでよい。後半で Pub/Sub 通知に変えて S6 / S7 と同じ流れに乗せるかを検討する(任意)。
- [ ] P10-R6 組織レベルの集約シンクを seed に作り、全プロジェクトのログ(監査ログを含む)を集める。シンクのフィルタで除外するログ(GKE のデバッグ、ヘルスチェックの成功ログなど)を決める。
- [ ] P10-R7 集約先はログバケット(Log Analytics を有効にすれば BigQuery から読める)と、D5 の BigQuery 直送のどちらにするかを決める。D5 は「組織レベルの集約シンクで BigQuery に送る」なので、ここで作るシンクと D5 のシンクを同じにするか分けるかを決めて、D5 側の担当と合わせる。
- [ ] P10-R8 データアクセス監査ログ(BigQuery、GCS、KMS)を有効にする範囲を決める(`google_organization_iam_audit_config` か `google_project_iam_audit_config`)。N11 のドライランと D27 の検証に必要。
- [ ] P10-R9 プロジェクトの `_Default` シンクで同じログを二重に保存しない設定(除外フィルタ、または `_Default` の無効化)を決める。

### 受け入れ基準

- [ ] `gcloud monitoring dashboards list --project=<scope-project>` にダッシュボードがあり、3種類の指標が値を表示している(スクリーンショット)。
- [ ] Dataflow のジョブを止めた状態で生成器を動かし続けると、滞留のアラートが発火してメールが届く。再開すると解消する。
- [ ] `gcloud logging sinks list --organization=<ORG_ID>` に集約シンクがあり、`include_children` が true。
- [ ] seed のログバケットで、data-proc の監査ログが検索できる(`gcloud logging read 'logName:"cloudaudit.googleapis.com" AND resource.labels.project_id="<data-proc>"' --bucket=<bucket> --location=asia-northeast1 --view=_AllLogs --project=<seed>`)。
- [ ] `terraform plan` で、ダッシュボードとアラートに差分がない。

### 証拠

- docs/evidence/P10-dashboard.png: ダッシュボードの画面
- docs/evidence/P10-alert-fired.png: アラートの発火と解消の記録
- docs/evidence/P10-log-sink.txt: シンクの一覧と、集約先でのログ検索の結果

### 関連する設計判断

- docs/adr/0111-monitoring-and-log-aggregation.md: アラートのしきい値の根拠、ログの集約先と除外の方針

### 注意点

- 監査ログのデータアクセスログは量が多く、Cloud Logging の取り込み料金がかかる。無料枠(プロジェクトあたり月50GiB)を超えないよう、対象サービスを絞る。
- 集約シンクの書き込み主体(`writer_identity`)に、集約先の書き込み権限を付け忘れるとログが黙って落ちる。
- ダッシュボードの JSON に含まれるプロジェクトIDは変数に置き換える(X10 の再構築でIDが変わるため)。`templatefile()` を使う。
