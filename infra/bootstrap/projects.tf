# infra/bootstrap/projects.tf
module "seed" {
  source          = "../modules/project"
  project_id      = "gtp-seed-aoyc"
  name            = "seed"
  folder_id       = google_folder.this["bootstrap"].folder_id   # ← ここで移動する
  billing_account = var.billing_account
  deletion_policy = "PREVENT"                                     # seed だけ削除保護(P1-R10)
  labels          = { boundary = "outside", component = "seed" }
  activate_apis = [
    "cloudidentity.googleapis.com", "cloudresourcemanager.googleapis.com",
    "bigquery.googleapis.com", "bigquerydatatransfer.googleapis.com",
    "pubsub.googleapis.com", "billingbudgets.googleapis.com",
    "cloudbilling.googleapis.com", "storage.googleapis.com",
  ]
}
