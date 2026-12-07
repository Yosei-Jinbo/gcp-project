provider "google" {
  region                = "asia-northeast1"
  billing_project       = "gtp-data-proc-aoyc" # Pub/Sub, BigQuery, IAM の API が有効なプロジェクト
  user_project_override = true
  default_labels        = { env = "prod", part = "p3", system = "data", managed-by = "terraform" }
}
