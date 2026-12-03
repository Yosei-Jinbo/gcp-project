# 共通 / 始める前に必要なもの・初日の作業・製品名の読み替え

> 出典: gcp-project-all.md「題材と前提条件」>「始める前に必要なもの」「製品名の読み替え」、「費用の管理」>「初日にやること」

## このセクションのゴール

組織、課金、GitHub 組織、モデル API の利用手段がそろい、Day 01 から Terraform で bootstrap 層を apply できる状態にする。課金データの BigQuery エクスポートと予算アラートが初日から動いている。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| PR1 | 独自ドメインと Cloud Identity Free の組織 | 必須 | 1.5h | 1 | なし |
| PR2 | 課金アカウントと予算 | 必須 | 0.5h | 1 | PR1 |
| PR3 | プロジェクト数の上限確認 | 必須 | 0.3h | 1 | PR2 |
| PR4 | GitHub 組織とプラン確認 | 必須 | 0.5h | 1 | なし |
| PR5 | コーディングエージェントのモデル API | 必須 | 0.5h | 6 | PR1 |
| PR6 | GPU 割り当て(M15、M16 に取り組む場合のみ) | 発展 | 0.2h | 7 | PR2 |
| PR7 | 初日にやること(予算アラート、課金エクスポート、走査上限) | 必須 | 1h | 1 | PR2 |
| PR8 | 作業端末の道具 | 必須 | 0.5h | 1 | なし |

## 前提

- 費用を自分で払える課金手段がある。無料トライアルのクレジットが残っていればそれを使う。
- この時点ではまだ Terraform の状態バケットがない。PR1〜PR3 と PR7 の一部は手作業(コンソールか gcloud)で行い、作業内容を runbook の「初回だけの手作業」に記録する。あとで Terraform に取り込めるものは取り込む(05-deliverables.md の runbook 参照)。

## PR1 独自ドメインと Cloud Identity Free の組織

- 区分: 必須 / 想定工数: 1.5h / 関門: 1 / 依存: なし

### 目的

Shared VPC、VPC Service Controls、組織ポリシー、フォルダは組織リソースがないと使えない。P1、P4、N2、N9、N11 のすべてがこれに依存する。

### やること

- [ ] PR1-R1 独自ドメインを1つ取得する(既に持っていれば流用)。DNS の TXT レコードを編集できるレジストラを選ぶ。
- [ ] PR1-R2 Cloud Identity Free に申し込み、ドメインの所有確認(TXT レコード)を通す。
- [ ] PR1-R3 特権管理者アカウントを1つ作り、2段階認証を有効にする。日常作業用のアカウントは別に作る。
- [ ] PR1-R4 組織が自動作成されたことを確認し、組織 ID を控える(以降 `org_id` として tfvars に入れる。リポジトリには秘密でない値として置いてよい)。
- [ ] PR1-R5 グループを作る: `gcp-org-admins@`、`gcp-billing-admins@`、`gcp-data-engineers@`、`tenant-a-users@`、`tenant-b-users@`、`gcp-unprivileged@`。D27、D28 の検証用に、テナントA利用者・テナントB利用者・権限なし利用者のテストユーザーを1人ずつ作る(Cloud Identity Free の無料ユーザー枠内)。
- [ ] PR1-R6 組織作成時に既定で付く「組織全体の Project Creator / Billing Account Creator」をドメイン全体から外す(P5 の最小権限の前提)。

### 確認方法

```bash
gcloud organizations list
gcloud organizations get-iam-policy <ORG_ID> --format=json | jq '.bindings[] | select(.members[] | contains("domain:"))'
```

### 完了条件

- [ ] `gcloud organizations list` に自分のドメインの組織が1件出る。
- [ ] 組織 IAM に `domain:` メンバーへの Project Creator / Billing Account Creator が残っていない。
- [ ] テスト用ユーザー3人とグループ6つがある。

## PR2 課金アカウントと予算

- 区分: 必須 / 想定工数: 0.5h / 関門: 1 / 依存: PR1

### やること

- [ ] PR2-R1 課金アカウントを組織に紐づける(無料トライアルのアカウントを使う場合も組織配下に移す)。
- [ ] PR2-R2 月額の上限を決める。決め方: 300h の作業期間(約4か月)の総額上限を先に決め、月割りにする。決めた値は 04-cost-management.md の表に記入する。
- [ ] PR2-R3 `gcp-billing-admins@` に課金アカウント管理者、Terraform 用 SA(P2 で作る)に課金アカウントユーザーを付ける前提をメモする。

### 確認方法

```bash
gcloud billing accounts list
gcloud billing accounts describe <BILLING_ID>
```

### 完了条件

- [ ] 課金アカウントが OPEN で、組織配下にある。

## PR3 プロジェクト数の上限確認

- 区分: 必須 / 想定工数: 0.3h / 関門: 1 / 依存: PR2

### やること

- [ ] PR3-R1 7プロジェクト(seed、net-host、platform、data-proc、data-lake、devtools、external)に加え、E3 の検証環境や再構築(X10)で一時的に削除待ちのプロジェクトが残ることを見込み、課金に紐づけられるプロジェクト数に余裕があるか確認する。削除したプロジェクトは30日間枠を消費する。
- [ ] PR3-R2 足りない場合は初日に引き上げを申請する(承認に数日かかる)。

### 完了条件

- [ ] 7つ以上 + 再構築1回分(合計14程度)をリンクできる見込みがある、または申請済み。

### 注意点

- X10 の全体再構築ではプロジェクトを消さず、プロジェクト内のリソースだけを破棄する方式も検討する。プロジェクト ID は削除後30日間再利用できないため、ID にランダム接尾辞を付けるかどうかを P1 で決める。

## PR4 GitHub 組織とプラン確認

- 区分: 必須 / 想定工数: 0.5h / 関門: 1 / 依存: なし

### やること

- [ ] PR4-R1 GitHub 組織を1つ作る。リポジトリ名は例として `gpu-telemetry-platform`(単一リポジトリ、E1)。
- [ ] PR4-R2 非公開リポジトリでブランチ保護、必須チェック、CODEOWNERS の強制、マージキューが使えるプランを確認する。使えない場合は「公開リポジトリにする」か「有料プランにする」かを決め、ADR 0001 に書く。公開にする場合は秘密情報を一切置かないことを前提に E14、E6 を設計する。
- [ ] PR4-R3 組織の 2FA 必須を有効にする。
- [ ] PR4-R4 GitHub App を作れる権限があることを確認する(E7、E12、E14 で使う)。

### 完了条件

- [ ] 組織とリポジトリがあり、ブランチ保護ルールの画面でマージキューと必須チェックが設定できる。

## PR5 コーディングエージェントのモデル API

- 区分: 必須 / 想定工数: 0.5h / 関門: 6 / 依存: PR1

### やること

- [ ] PR5-R1 使うモデルを1つ決める。候補は Gemini Enterprise Agent Platform(旧 Vertex AI)経由で呼べるモデル。経由させると Workload Identity 連携で鍵なしに認証でき(E15)、費用が GCP の課金データにまとまる(E16、X5)。
- [ ] PR5-R2 使うエージェント本体(既存のもの。自作しない、E12)が、選んだモデルと API エンドポイントに対応しているか確認する。
- [ ] PR5-R3 該当リージョンでモデルが使えるか、クォータ(1分あたりリクエスト数、トークン数)を確認する。
- [ ] PR5-R4 1作業あたり・1日あたりの費用上限の初期値を決める(E15 で実装)。

### 完了条件

- [ ] モデル名、エンドポイント、リージョン、クォータ、費用上限の初期値を ADR 0002 の下書きに記録した。

## PR6 GPU 割り当て(発展)

- 区分: 発展 / 想定工数: 0.2h / 関門: 7 / 依存: PR2

### やること

- [ ] PR6-R1 M15、M16 に取り組むかを前半のうちに決める。取り組む場合だけ、asia-northeast1 の Spot GPU(例: L4 または T4)の割り当てを申請する。
- [ ] PR6-R2 申請結果を runbook に記録する。

### 完了条件

- [ ] 取り組まないと決めた、または割り当てが承認された。

## PR7 初日にやること

- 区分: 必須 / 想定工数: 1h / 関門: 1 / 依存: PR2

### やること

- [ ] PR7-R1 予算と予算アラート(50%、80%、100%)を設定する。通知先はメールと Pub/Sub トピック(後で自動停止に使える)。最初は手作業で作り、seed ができたら Terraform(`google_billing_budget`)に取り込む。
- [ ] PR7-R2 課金データの BigQuery エクスポート(標準の使用料金、詳細な使用料金、料金)を有効にする。出力先は seed プロジェクトのデータセット `billing_export`(リージョン asia-northeast1)。seed がまだなければ、seed だけ先に手作業で作り、後で `terraform import` する。X5、X7 の材料になるので最優先にする。
- [ ] PR7-R3 BigQuery の1日あたり走査量の上限を、プロジェクト単位(`QueryUsagePerDay`)とユーザー単位で設定する。初期値は 04-cost-management.md で決める。
- [ ] PR7-R4 料金計算ツールで、前半の構成(GKE、Dataflow、Kafka、Bigtable、Cloud SQL、HA VPN、Airflow)を「使う日だけ作る」前提で見積もり、結果を docs/evidence/cost-estimate-first-half.md に残す。

### 確認方法

```bash
gcloud billing budgets list --billing-account=<BILLING_ID>
bq ls --project_id=<SEED_PROJECT> billing_export
gcloud services quota list --service=bigquery.googleapis.com --consumer=projects/<PROJECT> --filter="metric:query_usage"
```

### 完了条件

- [ ] 予算アラートが3段階で設定されている。
- [ ] 翌日以降、`billing_export` にテーブル `gcp_billing_export_v1_*` と `gcp_billing_export_resource_v1_*` が現れる。
- [ ] 走査量の上限が設定されている。

## PR8 作業端末の道具

- 区分: 必須 / 想定工数: 0.5h / 関門: 1 / 依存: なし

- [ ] PR8-R1 gcloud CLI、Terraform(バージョンを `.terraform-version` などで固定)、kubectl、gke-gcloud-auth-plugin、Go、Python(Beam 用)、Java(Beam を Java で書く場合)、Docker、jq を入れる。
- [ ] PR8-R2 `gcloud auth application-default login` は人の作業用にだけ使い、SA 鍵は作らない。Terraform のローカル実行は SA の権限借用(`impersonate_service_account`)で行う。
- [ ] PR8-R3 各ツールのバージョンを runbook に記録する。

## 製品名の読み替え

2026年4月の名称変更により、課題書は新名称で書かれている。Terraform のリソース名、gcloud のコマンド、API 名、IAM ロール名には旧名が残っているので、検索するときは旧名でも探す。

| 課題書での表記 | 旧名称 | Terraform のリソース名(例) | gcloud / API |
| --- | --- | --- | --- |
| Knowledge Catalog | Dataplex Universal Catalog | `google_dataplex_datascan`、`google_dataplex_glossary`、`google_dataplex_entry_group` | `gcloud dataplex`、`dataplex.googleapis.com` |
| Google Cloud Lakehouse | BigLake | `google_biglake_catalog`、`google_bigquery_table`(`biglake_configuration`)、`google_bigquery_connection` | `gcloud alpha biglake`、`biglake.googleapis.com` |
| Managed Service for Apache Spark | Dataproc | `google_dataproc_batch`、`google_dataproc_cluster` | `gcloud dataproc batches`、`dataproc.googleapis.com` |
| Managed Service for Apache Airflow | Cloud Composer | `google_composer_environment` | `gcloud composer`、`composer.googleapis.com` |
| Data Studio | Looker Studio | なし(Terraform 管理外。データソースは BigQuery 側の権限で管理) | なし |
| Gemini Enterprise Agent Platform | Vertex AI | `google_vertex_ai_*`(例: `google_vertex_ai_feature_online_store`、`google_vertex_ai_endpoint`) | `gcloud ai`、`aiplatform.googleapis.com` |
| BigQuery Sharing | Analytics Hub | `google_bigquery_analytics_hub_data_exchange`、`google_bigquery_analytics_hub_listing` | `analyticshub.googleapis.com` |
| Managed Service for Apache Kafka | (変更なし) | `google_managed_kafka_cluster`、`google_managed_kafka_topic` | `gcloud managed-kafka`、`managedkafka.googleapis.com` |

### 注意点

- 上表の Terraform リソース名は着手時点の google / google-beta プロバイダのドキュメントで必ず確認する。新名称のリソースが追加されている場合があるので、使う側を ADR 0003(プロバイダとバージョン固定)に書く。
- PDE の試験ガイドは旧名称で書かれている。用語集(D29)には新旧の両方を登録しておくと、試験対策にもなる。

## セクション完了の定義

- [ ] PR1〜PR5、PR7、PR8 の完了条件をすべて満たした。
- [ ] 手作業で行った操作がすべて runbook の「初回だけの手作業」に列挙されている。
