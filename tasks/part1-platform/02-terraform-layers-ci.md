# 第1部 プラットフォーム基盤 / Terraform の構成と鍵なしの CI

> 出典: gcp-project-all.md 第1部「必須要件」P2、P3

## このセクションのゴール

Terraform の状態を seed の Cloud Storage に置き、bootstrap、network、platform、data の4層に分ける。GitHub Actions から Workload Identity 連携で認証し、プルリクエストで plan、main へのマージで apply が走る状態にする。手元からの apply は seed を作る最初の1回だけにする。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| P2 | Terraform の構成 | 必須 | 3h | 1(2026-12-09) | P1 |
| P3 | 鍵なしのCI | 必須 | 3h | 1(2026-12-09) | P1、P2、GitHub 組織 |

## 前提

- P1 の seed プロジェクトがある(最初は手元の認証で apply し、P2 で状態を GCS に移す)。
- GitHub の組織と単一リポジトリ(E1 で使うものと同じ)がある。

## P2 Terraform の構成

- 区分: 必須
- 想定工数: 3h
- 関門: 1(2026-12-09)
- 依存: P1

### 目的

1つの状態に全リソースを入れると、plan が遅く、1つの失敗が全体を止め、権限も最大にせざるを得ない。層ごとに状態と実行権限を分け、層の間は出力値でだけつなぐ。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/bootstrap/ | 組織、フォルダ、プロジェクト、状態バケット、KMS、CI の ID 連携、組織ポリシー、ログ集約 |
| infra/network/ | Shared VPC、サブネット、Cloud Router、HA VPN、NAT、DNS、ファイアウォールポリシー、PSC、VPC Service Controls |
| infra/platform/ | GKE、Cloud SQL、Artifact Registry、監視 |
| infra/data/ | Pub/Sub、Kafka、Dataflow 関連、GCS、BigQuery、Bigtable、Knowledge Catalog、Datastream |
| infra/<層>/backend.tf | `backend "gcs"` の設定(bucket と prefix) |
| infra/<層>/remote_state.tf | 上流層の出力の読み込み(`terraform_remote_state`) |
| infra/<層>/outputs.tf | 下流層に渡す値 |
| infra/<層>/versions.tf | Terraform 本体と google / google-beta provider のバージョン固定 |
| infra/README.md | 層の依存関係図、apply の順番、層の間の出力値一覧 |
| .terraform-version または .tool-versions | Terraform 本体のバージョン固定 |

GCP 上に作るリソース:

| リソース | Terraform リソース名 |
| --- | --- |
| 状態バケット(seed) | `google_storage_bucket`(versioning 有効、uniform_bucket_level_access = true、CMEK は P6 で付与) |
| 層ごとの実行用サービスアカウント | `google_service_account`(tf-bootstrap、tf-network、tf-platform、tf-data) |
| 状態バケットへの層ごとの権限 | `google_storage_bucket_iam_member`(prefix 単位で分けるなら IAM Conditions で `resource.name.startsWith`) |

### 詳細要件

- [ ] P2-R1 状態バケットを seed に作り、オブジェクトのバージョン管理を有効にする。古い版を何世代・何日残すかをライフサイクルルールで決める。
- [ ] P2-R2 bootstrap 層は最初に手元の状態で apply し、`terraform init -migrate-state` で GCS に移す。この1回だけが手元からの apply であることを docs/runbook.md に書く。
- [ ] P2-R3 層ごとに `prefix` を分ける(例: `terraform/bootstrap`、`terraform/network`、`terraform/platform`、`terraform/data`)。
- [ ] P2-R4 層の間の受け渡しは `terraform_remote_state` か、出力値を Secret Manager / パラメータに書いて読む方式のどちらかに統一する。直接リソースIDをハードコードしない。
- [ ] P2-R5 渡す出力値の一覧を infra/README.md に表で書く(例: bootstrap → project_ids、project_numbers、kms_key_ids、ci_service_accounts。network → network_self_link、subnet_ids、gke_secondary_ranges、psc_subnet_id。platform → gke_cluster_name、artifact_registry_repo)。
- [ ] P2-R6 層ごとに実行用サービスアカウントを分け、その層が触るプロジェクトに必要なロールだけを付ける(network 層の SA は net-host の `roles/compute.networkAdmin` など)。誰にも owner / editor を付けない(P5 と共通)。
- [ ] P2-R7 provider は `google` と `google-beta` のバージョンを `~>` で固定し、`.terraform.lock.hcl` をリポジトリに含める。
- [ ] P2-R8 各層に `env` 変数を持たせるか、ワークスペースを使うかを決める(E3 の検証環境で層の一部を複製するため)。
- [ ] P2-R9 apply の順番(bootstrap → network → platform → data)と、destroy の逆順を infra/README.md と docs/runbook.md に書く。
- [ ] P2-R10 `terraform fmt -check`、`terraform validate`、`tflint` が全層で通る。

### 受け入れ基準

- [ ] `gsutil ls gs://<state-bucket>/terraform/` で4つの prefix が見える。
- [ ] `gcloud storage buckets describe gs://<state-bucket> --format="value(versioning_enabled)"` が True。
- [ ] 各層で `terraform init` が backend を GCS として初期化し、`terraform plan` が成功する。
- [ ] network 層の SA で data 層の plan を走らせると権限エラーになる(層ごとに権限が分かれている確認)。
- [ ] 上流層の出力名を変えると下流層の plan が失敗する(出力値でつながっている確認)。

### 証拠

- docs/evidence/P2-state-prefixes.txt: 状態バケットの一覧
- docs/evidence/P2-layer-permission-denied.txt: 他層の SA で plan したときの拒否

### 関連する設計判断

- docs/adr/0103-terraform-state-layers.md(08-design-decisions.md の「状態を4層に分けた境界」)

### 注意点

- 状態ファイルには機微な値(Cloud SQL のパスワードなど)が平文で入りうる。状態バケットの閲覧権限は CI の SA と管理者に限る。パスワードは Secret Manager で生成し、状態に残さない方法(`google_sql_user` の password を使わず IAM データベース認証にする等)を検討する。
- 層を分けると、上流層の destroy が下流層のリソースを残したまま失敗することがある。destroy は必ず逆順にする。

## P3 鍵なしのCI

- 区分: 必須
- 想定工数: 3h
- 関門: 1(2026-12-09)
- 依存: P1、P2

### 目的

CI にサービスアカウント鍵を渡さず、GitHub の OIDC トークンを Workload Identity 連携で GCP の短命トークンに交換する。第5部の配送経路(E1〜E6)の土台になる。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/bootstrap/wif.tf | Workload Identity プールとプロバイダ、SA の借用権限 |
| .github/workflows/terraform-plan.yml | プルリクエストで変更層の plan を実行し、結果をコメントする |
| .github/workflows/terraform-apply.yml | main へのマージで apply を実行する。GitHub Environments で承認を挟む(E5 の「承認つき apply」の先取り) |

GCP 上に作るリソース:

| リソース | Terraform リソース名 |
| --- | --- |
| Workload Identity プール | `google_iam_workload_identity_pool` |
| GitHub 用 OIDC プロバイダ | `google_iam_workload_identity_pool_provider`(issuer_uri = `https://token.actions.githubusercontent.com`) |
| SA 借用の許可 | `google_service_account_iam_member`(role = `roles/iam.workloadIdentityUser`、member = `principalSet://.../attribute.repository/<org>/<repo>` など) |

### 詳細要件

- [ ] P3-R1 プールとプロバイダは seed に作る。
- [ ] P3-R2 `attribute_mapping` で `google.subject`、`attribute.repository`、`attribute.repository_owner`、`attribute.ref`、`attribute.event_name` を取り込む。
- [ ] P3-R3 `attribute_condition` で組織とリポジトリを絞る(例: `assertion.repository_owner == '<org>' && assertion.repository == '<org>/<repo>'`)。条件なしのプロバイダは作らない。
- [ ] P3-R4 plan 用と apply 用で SA を分ける。plan 用はプルリクエスト(`attribute.ref` が任意)から借用でき、閲覧系ロールと状態の読み取りだけを持つ。apply 用は `ref == refs/heads/main` のときだけ借用できる(principalSet の属性で絞る)。
- [ ] P3-R5 層ごとに SA を分けた P2-R6 と組み合わせ、plan / apply × 4層の SA をどう束ねるかを決める(8個に分けるか、plan 用は1つにまとめるか)。
- [ ] P3-R6 ワークフローは `google-github-actions/auth` の `workload_identity_provider` と `service_account` を使い、`credentials_json` を使わない。`permissions: id-token: write, contents: read` を明示する。
- [ ] P3-R7 plan ワークフローは変更されたパス(`infra/<層>/**`)から対象層を決めて実行する(E2 のパス別実行の先取り)。plan の結果をプルリクエストのコメントに貼る。
- [ ] P3-R8 apply ワークフローは GitHub Environments(`production`)の必須レビュアーで承認を挟む。同じ層の apply が並行しないよう `concurrency` を設定する。
- [ ] P3-R9 状態のロックは GCS バックエンドの標準ロックを使う。ロックが残ったときの解除手順を docs/runbook.md に書く。
- [ ] P3-R10 bootstrap 層自身も CI から apply できるようにする(ただし bootstrap の apply 用 SA は組織レベルの強い権限を持つので、承認者を限定する)。

### 受け入れ基準

- [ ] プルリクエストを作ると plan ワークフローが成功し、plan の結果がコメントされる。
- [ ] main へマージすると承認待ちになり、承認後に apply が成功する。
- [ ] 別リポジトリ(フォーク等)から同じワークフローを動かすと `auth` ステップで失敗する(属性条件の確認)。
- [ ] プルリクエストのブランチから apply 用 SA を借用しようとすると `Permission 'iam.serviceAccounts.getAccessToken' denied` で失敗する。
- [ ] `gcloud iam service-accounts keys list --iam-account=<各SA> --managed-by=user` が全 SA で0件。

### 証拠

- docs/evidence/P3-plan-on-pr.png: プルリクエストのコメントと実行結果
- docs/evidence/P3-apply-on-merge.png: 承認と apply の実行記録
- docs/evidence/P3-denied-from-branch.txt: ブランチから apply 用 SA を借用したときの拒否
- docs/evidence/P3-no-sa-keys.txt: 鍵の一覧が0件である出力

### 関連する設計判断

- docs/adr/0104-keyless-ci-wif.md: 属性条件の設計、plan / apply の SA 分離

### 注意点

- Workload Identity プールは削除後30日間同じIDで作り直せない。X10 の再構築で名前が衝突するので、プールIDに接尾辞を持たせるか、プールは再構築の対象外(seed に残す)にするかを決める。
- `attribute_condition` にはプロバイダ作成時点で必須の場合がある(GitHub の OIDC に対しては条件を求める仕様)。
- 直接の Workload Identity 連携(SA を借用せず principal に直接ロールを付ける方式)も選べる。SA 借用方式と比べて、監査ログの見え方と付けられるロールの範囲を ADR-0104 に書く。
