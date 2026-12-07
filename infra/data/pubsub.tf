# S1 の入口. スキーマに合わないメッセージは publish の時点で拒否される(D1)
resource "google_pubsub_topic" "s1" {
  project                    = local.proc
  name                       = "s1-flow-records"
  message_retention_duration = "86400s" # 1 日. サブスクリプションをさかのぼって再処理できる長さ(D2-R1)

  schema_settings {
    schema   = google_pubsub_schema.s1.id
    encoding = "BINARY" # 生成器は proto.Marshal で送る
    # 受け付ける改訂の範囲(first_revision_id / last_revision_id)は, 改訂が 2 つになる X6 で決める.
    # 今は改訂が 1 つしかないので, 指定しなくても範囲は同じ.
  }
}

# D6 の直行経路: Dataflow を通さず raw テーブルに書く
resource "google_pubsub_subscription" "s1_bq_direct" {
  project = local.proc
  name    = "s1-bq-direct-sub"
  topic   = google_pubsub_topic.s1.id

  bigquery_config {
    table                 = "${local.lake}.${google_bigquery_dataset.raw.dataset_id}.${google_bigquery_table.s1_direct.table_id}"
    use_topic_schema      = true # メッセージの項目を同じ名前の列に分けて書く(D6-R1)
    write_metadata        = true # publish_time, message_id, attributes も残す(D6-R2)
    service_account_email = google_service_account.bq_direct.email # 専用の SA で書く(D6-R3)
  }
  # デッドレター(D6-R5)は Day 13 で足す

  # 権限は参照されないので, 先に付くよう明示する. 付く前に作ると作成に失敗するか, 配信が止まる
  depends_on = [
    google_bigquery_table_iam_member.bq_direct_writer,
    google_service_account_iam_member.pubsub_agent_token,
  ]
}
