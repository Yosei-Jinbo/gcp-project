# --- 生成器: S1 トピックへの publish だけ(P5) ---
resource "google_service_account" "generator" {
  project      = local.proc
  account_id   = "sa-generator"
  display_name = "S1 生成器(publish だけ). Day 07 で external の onprem-vm に置き換える"
}

# (B) sa-generator は, このトピックにだけ publish してよい(D2-R8)
resource "google_pubsub_topic_iam_member" "generator_publisher" {
  project = local.proc
  topic   = google_pubsub_topic.s1.name
  role    = "roles/pubsub.publisher"
  member  = google_service_account.generator.member
}

# (A) 手元から sa-generator の権限を借用できるようにする(鍵ファイルは作らない. PR8-R2)
resource "google_service_account_iam_member" "generator_impersonate" {
  service_account_id = google_service_account.generator.name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "group:gcp-data-engineers@gtpyard.com" # ops@ はこのグループに入っている
}

# --- BigQuery サブスクリプション: raw テーブルへの書き込みだけ(D6-R3) ---
# サブスクリプションと同じ data-proc に置く(プロジェクトをまたいだ SA の利用を避ける)
resource "google_service_account" "bq_direct" {
  project      = local.proc
  account_id   = "sa-bq-direct"
  display_name = "S1 直行経路の BigQuery サブスクリプション"
}

# (D) sa-bq-direct は, このテーブルにだけ書いてよい
resource "google_bigquery_table_iam_member" "bq_direct_writer" {
  project    = local.lake
  dataset_id = google_bigquery_dataset.raw.dataset_id
  table_id   = google_bigquery_table.s1_direct.table_id
  role       = "roles/bigquery.dataEditor"
  member     = google_service_account.bq_direct.member
}

# (C) Pub/Sub のサービスエージェントは, sa-bq-direct の権限を借りて BigQuery に書く
resource "google_service_account_iam_member" "pubsub_agent_token" {
  service_account_id = google_service_account.bq_direct.name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "serviceAccount:${local.pubsub_agent}"
}

# (E) 生成器の VM の SA も, このトピックにだけ publish してよい(Day 05).
# 方式 B: sa-generator を借りず, 直接付ける. 手元からは今までどおり sa-generator を借りる
resource "google_pubsub_topic_iam_member" "generator_vm_publisher" {
  project = local.proc
  topic   = google_pubsub_topic.s1.name
  role    = "roles/pubsub.publisher"
  member  = "serviceAccount:${data.terraform_remote_state.platform.outputs.generator_vm_sa}"
}
