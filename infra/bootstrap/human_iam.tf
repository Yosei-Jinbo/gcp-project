# 人に付ける権限. 人ではなくグループに付ける(PR1-R5).
# 仕組みの全体は docs/security.md の「Day 05: VM に SSH で入るまで」.
locals {
  # 生成器の VM に入って動かす人. ops@ が入っている. data 層の sa-generator の借用も同じグループ
  operator = "group:gcp-data-engineers@gtpyard.com"

  human_project_roles = {
    "platform compute.viewer"             = { project = "platform", role = "roles/compute.viewer" }             # VM を探す. gcloud compute ssh が instances.get を呼ぶ
    "platform compute.osLogin"            = { project = "platform", role = "roles/compute.osLogin" }            # OS Login でログインする. sudo なし
    "platform iap.tunnelResourceAccessor" = { project = "platform", role = "roles/iap.tunnelResourceAccessor" } # IAP のトンネルを開く
  }
}

# VM 用の SA の serviceAccountUser(SA 付きの VM に OS Login で入るのに要る)は,
# SA を作る platform 層で, SA の単位で付ける(PR-C)
resource "google_project_iam_member" "human" {
  for_each = local.human_project_roles
  project  = module.project[each.value.project].project_id
  role     = each.value.role
  member   = local.operator
}
