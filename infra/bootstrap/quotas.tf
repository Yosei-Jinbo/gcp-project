locals {
  bq_quota = { "/d/project" = "204800", "/d/project/user" = "102400" }   # MiB 単位
  bq_quota_targets = {
    for pair in setproduct(["data-proc", "data-lake"], keys(local.bq_quota)) :
    "${pair[0]}${pair[1]}" => { project = pair[0], limit = pair[1] }
  }
}

resource "google_service_usage_consumer_quota_override" "bq" {
  provider       = google-beta
  for_each       = local.bq_quota_targets
  project        = module.project[each.value.project].project_id
  service        = "bigquery.googleapis.com"
  metric         = urlencode("bigquery.googleapis.com/quota/query/usage")
  limit          = urlencode(each.value.limit)
  override_value = local.bq_quota[each.value.limit]
  force          = true
  depends_on     = [module.project]
}
