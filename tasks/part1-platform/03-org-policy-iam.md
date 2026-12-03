# 第1部 プラットフォーム基盤 / 組織ポリシーと IAM

> 出典: gcp-project-all.md 第1部「必須要件」P4、P5

## このセクションのゴール

鍵と外部IPを組織ポリシーで禁止したまま、ワークロードごとの専用サービスアカウントで全体が動く状態にする。オーナーと編集者のロールは誰にも付けず、data-proc のジョブが data-lake に触れる権限はデータセット単位とバケット単位でだけ与える。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| P4 | 組織ポリシー | 必須 | 2h | 1(2026-12-09) | P1、P2 |
| P5 | IAM | 必須 | 3h | 2(2026-12-23)。各部のワークロード追加に合わせて増やし、関門3で確定 | P1、P2、P3 |

## 前提

- 作業者に組織レベルで `roles/orgpolicy.policyAdmin` が付いている(bootstrap 層の apply 用 SA にも付ける)。
- P1 のフォルダとプロジェクトがある。

## P4 組織ポリシー

- 区分: 必須
- 想定工数: 2h
- 関門: 1(2026-12-09)
- 依存: P1、P2

### 目的

「鍵を作らない」「外部IPを付けない」を、守るべき約束ではなく作れない状態にする。前半の合格条件「禁止の強制」の根拠になる。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/bootstrap/org_policies.tf | 6つの制約を組織レベルで強制する |
| infra/bootstrap/org_policy_exceptions.tf | 例外が必要になった場合だけ、フォルダかプロジェクト単位で上書きする(最初は空) |

GCP 上に作るリソース(すべて `google_org_policy_policy`、parent = `organizations/<ORG_ID>`):

| 目的 | 制約名 | 種別 | 設定 |
| --- | --- | --- | --- |
| SA 鍵の作成禁止 | `iam.disableServiceAccountKeyCreation` | ブール | enforce = TRUE |
| VM の外部IP禁止 | `compute.vmExternalIpAccess` | リスト | deny_all = TRUE |
| デフォルトネットワークの作成スキップ | `compute.skipDefaultNetworkCreation` | ブール | enforce = TRUE |
| ロケーション制限 | `gcp.resourceLocations` | リスト | allowed_values = `in:asia-northeast1-locations`、`in:asia-northeast2-locations` |
| バケットの均一なアクセス制御 | `storage.uniformBucketLevelAccess` | ブール | enforce = TRUE |
| OS Login 必須 | `compute.requireOsLogin` | ブール | enforce = TRUE |

### 詳細要件

- [ ] P4-R1 6つの制約を組織レベルに設定し、下位で上書きしない(`inherit_from_parent` は使わない)。
- [ ] P4-R2 `gcp.resourceLocations` は値グループ(`in:asia-northeast1-locations` など)を使う。グローバルリソース(`global`)が必要なサービス(Cloud DNS、グローバルLB、IAM など)が拒否されないかを確かめ、必要なら許可値を足す。足した値と理由を ADR-0105 に書く。
- [ ] P4-R3 `iam.disableServiceAccountKeyUpload` も合わせて有効にするかを決める(外部で作った鍵のアップロード禁止)。
- [ ] P4-R4 `iam.automaticIamGrantsForDefaultServiceAccounts` を有効にし、既定 SA に編集者ロールが自動付与されないようにするかを決める(P1-R6 と合わせて判断)。
- [ ] P4-R5 新しい制約は、先にドライラン(`dry_run_spec`)で違反の有無を見てから `spec` に移す手順を runbook に書く。
- [ ] P4-R6 組織ポリシーの設定は、プロジェクトを作るより先に apply する(後から有効にすると既存リソースは残る)。apply 順を infra/README.md に反映する。
- [ ] P4-R7 Cloud Asset Inventory で外部IPと鍵を検索するクエリを用意し、合格条件の証拠に使う。

### 受け入れ基準

- [ ] `gcloud org-policies list --organization=<ORG_ID>` に6つの制約が表示される。
- [ ] 外部IPつきVMの作成が拒否される: `gcloud compute instances create test-ext --zone=asia-northeast1-a --project=<platform> --network-interface=subnet=<subnet>` → `Constraint constraints/compute.vmExternalIpAccess violated`。
- [ ] SA 鍵の作成が拒否される: `gcloud iam service-accounts keys create /dev/null --iam-account=<sa>` → `Constraint constraints/iam.disableServiceAccountKeyCreation violated`。
- [ ] 東京・大阪以外のバケット作成が拒否される: `gcloud storage buckets create gs://<name> --location=us-central1` → ロケーション制約違反。
- [ ] Cloud Asset Inventory で0件になる:
  - `gcloud asset search-all-resources --scope=organizations/<ORG_ID> --asset-types=iam.googleapis.com/ServiceAccountKey --query="keyType=USER_MANAGED"`
  - `gcloud asset search-all-resources --scope=organizations/<ORG_ID> --asset-types=compute.googleapis.com/Instance --query="networkInterfaces.accessConfigs.natIP:*"`(クエリ式は実際の属性名を確かめて調整する)

### 証拠

- docs/evidence/P4-org-policies.txt: 制約一覧
- docs/evidence/P4-deny-external-ip.txt、docs/evidence/P4-deny-sa-key.txt、docs/evidence/P4-deny-location.txt: 拒否の出力
- docs/evidence/P4-asset-inventory-zero.txt: Asset Inventory の検索結果

### 関連する設計判断

- docs/adr/0105-org-policy-baseline.md: 6制約に足した制約、グローバルの扱い、例外の運用

### 注意点

- `compute.requireOsLogin` を有効にすると、擬似オンプレのVMへのSSHはOS Login(IAP 経由の TCP 転送 + `roles/compute.osAdminLogin`)になる。IAP の TCP 転送用ファイアウォール許可(35.235.240.0/20)を N9 で入れる。
- Dataflow ワーカーに外部IPを付けないには、パイプラインオプション `--no_use_public_ips`(Python)/ `--usePublicIps=false`(Java)が必要。付け忘れると組織ポリシーでジョブが失敗する。
- GKE の限定公開ノードは外部IPを持たないので `compute.vmExternalIpAccess` に抵触しない。

## P5 IAM

- 区分: 必須
- 想定工数: 3h
- 関門: 2(2026-12-23)、関門3(2027-01-06)で全ワークロード分を確定
- 依存: P1、P2、P3

### 目的

ワークロードごとに主体を分け、どの処理がどのデータに触れたかを監査ログで追えるようにする。プロジェクトをまたぐ権限を最小の単位で付ける設計を、処理と保存を分けたことで避けられなくする。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/bootstrap/iam_org.tf | 組織とフォルダのロール(管理者グループ、CI) |
| infra/platform/iam.tf | GKE ノード、GKE ワークロード、Cloud SQL 用の SA と権限 |
| infra/data/iam.tf | Dataflow、Spark、Airflow、Datastream、BigQuery サブスクリプション用の SA と権限 |
| infra/modules/workload-sa/ | SA 作成と、プロジェクト・データセット・バケット単位のロール付与をまとめる自作モジュール(任意) |
| docs/iam-matrix.md | 主体 × リソース × ロールの対応表(提出物 docs/ の一部) |

GCP 上に作るリソース:

| リソース | Terraform リソース名 |
| --- | --- |
| ワークロード SA | `google_service_account` |
| プロジェクト単位の付与 | `google_project_iam_member`(authoritative な `_binding` / `_policy` を使うかは方針を決める) |
| データセット単位の付与 | `google_bigquery_dataset_iam_member` |
| テーブル単位の付与(必要時) | `google_bigquery_table_iam_member` |
| バケット単位の付与 | `google_storage_bucket_iam_member` |
| トピック・サブスクリプション単位 | `google_pubsub_topic_iam_member`、`google_pubsub_subscription_iam_member` |
| GKE Workload Identity の対応付け | `google_service_account_iam_member`(role = `roles/iam.workloadIdentityUser`、member = `serviceAccount:<project>.svc.id.goog[<ns>/<ksa>]`) |

最低限作る SA の一覧(名前は例):

| SA | 置き場所 | 用途 | 触れるリソース |
| --- | --- | --- | --- |
| gke-nodes | platform | GKE ノード | ログ・メトリクスの書き込み、Artifact Registry の読み取り |
| s2-generator | platform | S2 生成器(KSA と対応) | Kafka への書き込み |
| serving-api | platform | 配信API(D23) | Bigtable 読み取り、mart データセット読み取り |
| reprocessor | platform | 再処理ワーカー(P8) | DLQ サブスクリプションの購読、S1 トピックへの publish |
| dataflow-stream | data-proc | D7 のストリーミングジョブ | Pub/Sub 購読、Kafka 読み取り、raw / staging データセット書き込み、Bigtable 書き込み、一時バケット |
| spark-batch | data-proc | D15 | S5 の取り込みバケット読み取り、Iceberg バケット書き込み |
| airflow | data-proc | D22 | Dataform の起動、Spark バッチの起動、品質スキャンの起動 |
| datastream | data-proc | D4 | (サービスエージェントを使う。必要な権限を特定する) |
| bq-subscription | data-lake | D6 | (Pub/Sub サービスエージェントに raw テーブル書き込みを付与) |
| onprem-vm | external | 擬似オンプレのVM | S1 トピックへの publish、S5 バケットへの書き込み |

### 詳細要件

- [ ] P5-R1 `roles/owner` と `roles/editor` を誰にも付けない。作業者本人にもプロジェクト単位では付けず、必要な管理ロールを列挙する。
- [ ] P5-R2 人への付与は Cloud Identity のグループ(例: `gcp-admins@`、`data-analysts@`、`tenant-a-users@`)に対して行い、ユーザー個人には付けない。
- [ ] P5-R3 data-proc の SA が data-lake に触れる権限は、`google_bigquery_dataset_iam_member` と `google_storage_bucket_iam_member` でだけ与える。data-lake のプロジェクト単位で付けてよいのは `roles/bigquery.jobUser` など、データに触れないロールに限る。
- [ ] P5-R4 BigQuery のジョブをどのプロジェクトで実行するか(課金先)を決める。Dataflow の書き込みは data-proc、分析クエリは data-lake か利用者のプロジェクト、などを docs/iam-matrix.md に書く。
- [ ] P5-R5 Dataflow のワーカー SA には `roles/dataflow.worker` を data-proc に付け、Shared VPC のサブネット利用権限(N2)と、CMEK 鍵の利用権限(P6)を合わせて付ける。
- [ ] P5-R6 サービスエージェント(Pub/Sub、Dataflow、Datastream、BigQuery、GKE)に必要な権限を洗い出し、表にする。CMEK(P6)と Shared VPC(N2)で追加が必要になるものを含める。
- [ ] P5-R7 GKE のワークロードは KSA と GSA を対応付ける方式か、principal を直接 IAM に書く方式(`principal://iam.googleapis.com/projects/<number>/locations/global/workloadIdentityPools/<project>.svc.id.goog/subject/ns/<ns>/sa/<ksa>`)かを選ぶ。
- [ ] P5-R8 authoritative なリソース(`_binding`、`_policy`)と追加型(`_member`)のどちらを使うかを決め、混在させない範囲を決める。authoritative を使うとコンソールで足した権限が消える一方、E10 のドリフト検出が効きやすい。
- [ ] P5-R9 IAM Conditions を1つ以上使う(例: 状態バケットの prefix ごとの権限、営業時間外の一時権限は P12)。
- [ ] P5-R10 docs/iam-matrix.md を作り、X9 の権限の最小化で比較の起点にする。

### 受け入れ基準

- [ ] owner / editor が0件:
  `gcloud asset search-all-iam-policies --scope=organizations/<ORG_ID> --query="policy:(roles/owner OR roles/editor)"` の結果に人も SA も出ない(組織作成者に自動で付く owner は外したことを確認する)。
- [ ] dataflow-stream の SA で、許可していない mart データセットにクエリすると `Access Denied` になる(`gcloud auth print-access-token --impersonate-service-account` と `bq query` で確認)。
- [ ] data-lake のプロジェクトIAMに data-proc の SA が jobUser 以外で出てこない: `gcloud projects get-iam-policy <data-lake> --flatten="bindings[].members" --filter="bindings.members:<sa>"`。
- [ ] GKE の Pod から `curl -H "Metadata-Flavor: Google" http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/email` が対応付けた GSA(または KSA の principal)を返す。

### 証拠

- docs/evidence/P5-no-owner-editor.txt: IAM ポリシー検索の結果
- docs/evidence/P5-dataset-scope-denied.txt: 権限外データセットへのアクセス拒否
- docs/iam-matrix.md: 主体とロールの対応表

### 関連する設計判断

- docs/adr/0106-iam-workload-identities.md: SA の切り方、authoritative / 追加型の方針、課金先プロジェクトの決め方

### 注意点

- 組織を作った人には組織レベルで `roles/resourcemanager.organizationAdmin` が付き、プロジェクト作成者にはプロジェクトの owner が付く。Terraform でプロジェクトを作ると CI の SA が owner になる場合があるので、作成後に外す処理を入れる。
- BigQuery サブスクリプションは Pub/Sub のサービスエージェント(`service-<data-proc番号>@gcp-sa-pubsub.iam.gserviceaccount.com`)がテーブルに書く。サービスアカウント指定の書き込みにするかも選べる。
- Datastream から BigQuery への書き込みは Datastream のサービスエージェントが行う。宛先データセットの権限とCMEK鍵の権限が必要。
