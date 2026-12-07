# Terraform
GCP(Google Cloud Platform)のリソース(project, VPC, GKE, BigQuery等)をコード(HCL)で宣言して作るツール.
理想の状態を書いて, 実際の状態になるようにTerraformが調整（宣言的）.

## 各概念

| 概念 | 意味 |
|---|---|
| provider | 操作する相手のプラグイン(`google`, `google-beta`). バージョンを固定する(ADR 0003) |
| resource | 作るもの1つ(例: `google_container_cluster`) |
| variable / tfvars | 入力値. `gke_node_count = 0` のようなフラグで, コストを抑える切り替えをする(04-cost-management.md) |
| state | 「Terraformが何を作ったか」の記録. GCSバケットに置き, チームとCIで共有する |
| module | 再利用できるリソースのまとまり |
| plan / apply | `plan` で差分を確認し, `apply` で反映する |
| import | 手作業で作ったものをTerraformの管理下に入れる(PR7の予算や課金エクスポートで使う) |

## コード例

### 基本のワークフロー

```bash
terraform init      # provider のダウンロードと backend(GCS) への接続
terraform fmt       # 整形
terraform validate  # 構文チェック
terraform plan      # 差分を確認(ここを必ず読む)
terraform apply     # 反映(この課題では CI からだけ. 例外は bootstrap 層)
terraform destroy   # 全部消す
```

### 設定の骨格

```hcl
terraform {
  required_version = "~> 1.14"            # .terraform-version と合わせる
  required_providers {
    google = { source = "hashicorp/google", version = "~> 7.0" }
  }
  backend "gcs" {
    bucket = "<seedプロジェクトの state バケット>"
    prefix = "platform"                    # 層ごとに state を分ける
  }
}

provider "google" {
  project = var.project_id
  region  = "asia-northeast1"
  # SA鍵は作らず, 権限借用で実行する(PR8-R2)
  impersonate_service_account = "sa-tf-platform@<seed>.iam.gserviceaccount.com"
  default_labels = {                       # R8-R1
    managed-by = "terraform"
    env        = var.env
  }
}
```

### state を層に分ける

- state は bootstrap / network / platform / data の4層に分ける(P2).
- 層を分けると, 1回の `apply` で壊れる範囲が小さくなり, 権限も層ごとに分けられる.
- `apply -target` には頼らない(04-cost-management.md).

## 参照(ほかのリソースの値を読む)

`google_service_account.generator.member` のように, 「種類.名前.属性」でほかのリソースの値を読む.

```hcl
resource "google_service_account" "generator" {   # 宣言: 種類 と 名前 を決める
  project    = local.proc
  account_id = "sa-generator"
}
```

```
google_service_account . generator . member
        |                    |          |
       種類                 名前       属性(このリソースの何を読むか)
  (resource の 1 つ目)  (2 つ目)
```

- 種類: GCP の何を作るか(SA, トピック, テーブルなど). provider が決めた名前.
- 名前: 自分で付けた呼び名. 同じ種類を 2 つ作るときに区別するためのもので, GCP 上の名前とは関係ない(`generator`, `bq_direct`).
- 属性: そのリソースが持つ値.

### 属性には 2 種類ある

```
自分で書いた値                GCP が作ったあとに決まる値
--------------------------   ------------------------------------------------------------
project    = local.proc      email  = "sa-generator@gtp-data-proc-aoyc.iam.gserviceaccount.com"
account_id = "sa-generator"  name   = "projects/gtp-data-proc-aoyc/serviceAccounts/sa-generator@..."
                             member = "serviceAccount:sa-generator@gtp-data-proc-aoyc.iam.gserviceaccount.com"
```

右側の値は apply してリソースができるまで決まらない. 参照で読めば, 自分で書き写さずに済む.

### 例: infra/data/iam.tf の参照

| 書き方 | 実際に入る値 | 使っている所 |
|---|---|---|
| `google_service_account.generator.member` | `serviceAccount:sa-generator@gtp-data-proc-aoyc.iam.gserviceaccount.com` | 誰に publish を許すか |
| `google_service_account.generator.name` | `projects/gtp-data-proc-aoyc/serviceAccounts/sa-generator@...` | どの SA を借りてよいか |
| `google_pubsub_topic.s1.name` | `s1-flow-records` | どのトピックか |
| `google_service_account.bq_direct.email` | `sa-bq-direct@gtp-data-proc-aoyc.iam.gserviceaccount.com` | サブスクリプションが誰の権限で書くか |
| `google_bigquery_table.s1_direct.table_id` | `s1_flow_records_direct` | どのテーブルか |

同じ SA でも, 使う所によって求められる形が違う. 権限の「誰に」は `serviceAccount:` 付きの `member`, 「どの SA か」はフルパスの `name`. 正しい形の属性を選べば, 文字列を組み立てなくてよい.

### 参照すると順番も決まる

```
google_service_account.generator                     先に作る(member の値が決まる)
        |
        |  .member を読む
        v
google_pubsub_topic_iam_member.generator_publisher   あとで作る
```

Terraform は参照を見て, 「SA ができないと member が分からないので, SA を先に作る」と判断する. だから順番を自分で書かなくてよい. 参照のない関係(権限とそれを使うリソースなど)だけ, `depends_on` で順番を明示する.

### ほかの形の参照

先頭の語で, どこから読むかが変わる.

| 書き方 | 読む先 | 例 |
|---|---|---|
| `種類.名前.属性` | この層で作るリソース | `google_pubsub_topic.s1.id` |
| `local.名前` | locals で付けた名前 | `local.proc` → `gtp-data-proc-aoyc` |
| `data.種類.名前.属性` | 既にあるものを読んだ結果 | `data.terraform_remote_state.bootstrap.outputs.project_ids` |
| `var.名前` | 変数(外から渡す値) | `var.billing_account` |
| `module.名前.出力` | モジュールの出力 | `module.project["data-proc"].project_id` |

文字列の中で使うときは `"${...}"` で囲む.

```hcl
member = "serviceAccount:${local.pubsub_agent}"   # ${ } の中に local.pubsub_agent の値が入る
```

### どの属性があるかを調べる

- Terraform Registry の provider のドキュメントで, リソースのページの「Attributes Reference」を見る.
- apply したあとなら, `terraform state show google_service_account.generator` で実際の値が全部出る.
