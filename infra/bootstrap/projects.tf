# infra/bootstrap/projects.tf
module "seed" {
  source          = "../modules/project"
  project_id      = "gtp-seed-aoyc"
  name            = "seed"
  folder_id       = google_folder.this["bootstrap"].folder_id # ← ここで移動する
  billing_account = var.billing_account
  deletion_policy = "PREVENT" # seed だけ削除保護(P1-R10)
  labels          = { boundary = "outside", component = "seed", owner = "self", cost-center = "shared" }
  activate_apis = [
    "cloudidentity.googleapis.com", "cloudresourcemanager.googleapis.com",
    "bigquery.googleapis.com", "bigquerydatatransfer.googleapis.com",
    "pubsub.googleapis.com", "billingbudgets.googleapis.com",
    "cloudbilling.googleapis.com", "storage.googleapis.com",
    "iam.googleapis.com", # quota project が seed なので, SA を操作する呼び出しに要る
    "iamcredentials.googleapis.com", # 手元から SA の権限を借用する(短命のトークンを発行する)呼び出しに要る
    "sts.googleapis.com", # GitHubのOIDCトークンをGoogleのトークンに交換
    "orgpolicy.googleapis.com", # 組織ポリシーを読み書きする(P4). quota project が seed なので seed で有効にする
    "cloudasset.googleapis.com", # 外部 IP と鍵を組織全体で検索する(P4-R7)
    "oslogin.googleapis.com", # gcloud compute ssh が ops@ の OS Login のプロフィールに鍵を登録する. gcloud の quota project が seed なので seed で有効にする
  ]
}

# VPC SC(Service Controls; Google APIへのアクセス制御)内
locals {
  projects = {
    net-host  = { folder = "platform", boundary = "inside",  cost = "shared",    sa = "DISABLE",
                  apis = ["compute", "dns", "networkmanagement", "logging", "monitoring",
                          "cloudresourcemanager"] } # network 層の quota project. プロジェクトの IAM を読み書きするのに要る
    platform  = { folder = "platform", boundary = "inside",  cost = "shared",    sa = "DISABLE",
                  apis = ["compute", "container", "sqladmin", "logging", "monitoring",
                          "iam",   # platform 層が VM 用の SA を作る(platform 層の quota project は platform)
                          "iap"] } # IAP 経由の SSH(Day 05)
    data-proc = { folder = "data",     boundary = "inside",  cost = "analytics", sa = "DISABLE",
                  apis = ["compute", "pubsub", "managedkafka", "dataflow", "dataproc", "composer",
                          "datastream", "aiplatform", "bigquery", "bigquerystorage",
                          "iam"] } # iam: data 層が SA を作る(data 層の quota project は data-proc)
    data-lake = { folder = "data",     boundary = "inside",  cost = "analytics", sa = null,
                  apis = ["bigquery", "bigquerystorage", "storage", "bigtableadmin", "dataplex",
                          "datacatalog", "dlp", "analyticshub"] }
    devtools  = { folder = "devtools", boundary = "outside", cost = "devtools",  sa = "DISABLE",
                  apis = ["compute", "container", "artifactregistry"] }
    external  = { folder = "external", boundary = "outside", cost = "shared",    sa = "DISABLE",
                  apis = ["compute", "bigquery", "analyticshub", "storage"] }
  }
}

# 課金アカウントのプロジェクト数の上限(PR3)が上がるまで, 課金を付けないプロジェクト.
# 課金がないと API を有効にできないので, API と既定の SA の設定も止める.
# 上限が上がったら空にする(worklog 2026-12-07).
locals {
  billing_pending = ["devtools", "external"]
}

module "project" {
  source          = "../modules/project"
  for_each        = local.projects
  project_id      = "gtp-${each.key}-aoyc"
  name            = each.key
  folder_id       = google_folder.this[each.value.folder].folder_id
  billing_account = contains(local.billing_pending, each.key) ? null : var.billing_account
  activate_apis   = contains(local.billing_pending, each.key) ? [] : [for a in each.value.apis : "${a}.googleapis.com"]
  default_service_account_action = contains(local.billing_pending, each.key) ? null : each.value.sa
  labels = {
    component = each.key, boundary = each.value.boundary,
    owner = "self", cost-center = each.value.cost
  }
}
