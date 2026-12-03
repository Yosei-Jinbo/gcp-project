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