# infra/modules/project/main.tf
resource "google_project" "this" {
  project_id          = var.project_id
  name                = var.name
  folder_id           = var.folder_id
  billing_account     = var.billing_account
  labels              = var.labels
  auto_create_network = false
  deletion_policy     = var.deletion_policy
}

resource "google_project_service" "this" {
  for_each           = toset(var.activate_apis)
  project            = google_project.this.project_id
  service            = each.value
  disable_on_destroy = false # 作り直しのとき API の再有効化を待たずに済む(README に理由を書く)
}

# 既定の Compute Engine SA を無効にする(P1-R6). 理由は README を参照.
# action = DISABLEならSAを無効化する
resource "google_project_default_service_accounts" "this" {
  count          = var.default_service_account_action == null ? 0 : 1
  project        = google_project.this.project_id
  action         = var.default_service_account_action
  restore_policy = "REVERT_AND_IGNORE_FAILURE"
  depends_on     = [google_project_service.this]
}
