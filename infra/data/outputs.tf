output "s1_topic" {
  value = google_pubsub_topic.s1.id
}
output "s1_raw_table" {
  value = "${local.lake}.${google_bigquery_dataset.raw.dataset_id}.${google_bigquery_table.s1_direct.table_id}"
}
output "generator_sa" {
  value = google_service_account.generator.email # 生成器の --impersonate に渡す値
}
