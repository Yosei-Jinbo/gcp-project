# modules/project

プロジェクトを作る唯一のモジュール(P1-R3). モジュールの外で `google_project` を書かない.

## 入力

| 名前 | 型 | 既定値 | 説明 |
|---|---|---|---|
| project_id | string | 必須 | `gtp-<名前>-aoyc` |
| name | string | 必須 | 表示名 |
| folder_id | string | 必須 | 数字だけ(`google_folder.x.folder_id`) |
| billing_account | string | 必須 | 変数で受け, 直書きしない(P1-R9) |
| labels | map(string) | {} | 下の「ラベル」 |
| activate_apis | list(string) | [] | 有効にする API(P1-R8) |
| deletion_policy | string | DELETE | seed だけ PREVENT(P1-R10) |
| default_service_account_action | string | null | compute を有効にするプロジェクトは DISABLE(P1-R6) |

## 出力

| 名前 | 説明 |
|---|---|
| project_id | プロジェクト ID |
| project_number | サービスエージェント(`service-<番号>@...`)を組み立てるのに使う(P1-R11) |

## ラベル(P1-R7)

| キー | 付け方 | 値 |
|---|---|---|
| env, part, system, managed-by | provider の default_labels | prod / p1 / platform / terraform |
| component | モジュールの labels | プロジェクト名(net-host など) |
| boundary | 同上 | inside / outside(VPC Service Controls の境界) |
| owner | 同上 | self(人が作った). agent は後半のエージェント用 |
| cost-center | 同上 | analytics(data-proc, data-lake), devtools(devtools), shared(その他) |

## 設計の理由

- `disable_on_destroy = false`(P1-R4): destroy でプロジェクトごと消えるので, API を個別に無効にする必要はない. 無効にすると, 作り直しのときに再有効化を待つことになり, 依存する API があると無効化自体が失敗することもある.
- `auto_create_network = false`(P1-R5): default ネットワークを作らない. P4 の組織ポリシー(`compute.skipDefaultNetworkCreation`)と二重に守る.
- 既定の SA は DISABLE(P1-R6): この組織では `iam.automaticIamGrantsForDefaultServiceAccounts` が有効で, 既定の SA に Editor は付かない. DEPRIVILEGE では何も変わらない. P5 で専用の SA を使うので, 指定漏れにすぐ気づけるよう無効にする.

## 使い方

```hcl
module "project" {
  source          = "../modules/project"
  project_id      = "gtp-data-lake-aoyc"
  name            = "data-lake"
  folder_id       = google_folder.this["data"].folder_id
  billing_account = var.billing_account
  activate_apis   = ["bigquery.googleapis.com", "storage.googleapis.com"]
  labels          = { component = "data-lake", boundary = "inside", owner = "self", cost-center = "analytics" }
  # compute を有効にするプロジェクトだけ
  # default_service_account_action = "DISABLE"
}
```
