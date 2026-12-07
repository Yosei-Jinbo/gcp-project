resource "google_bigquery_dataset" "raw" {
  project    = local.lake
  dataset_id = "raw"
  location   = local.location
}

# 列は schemas/s1/flow_record_v1.proto と一致させる(D6-R1). 後半は E8 でこの定義を自動生成する.
# raw は届いたものをそのまま受ける場所なので, 列はすべて NULLABLE にする. 検査は下流で行う.
resource "google_bigquery_table" "s1_direct" {
  project             = local.lake
  dataset_id          = google_bigquery_dataset.raw.dataset_id
  table_id            = "s1_flow_records_direct"
  deletion_protection = false # 中身は生成器で再現できる. X10 の作り直しで消せるようにする

  time_partitioning {
    type  = "DAY"
    field = "event_time" # D6-R4
  }

  schema = jsonencode([
    # write_metadata = true で Pub/Sub が書く列
    { name = "subscription_name", type = "STRING" },
    { name = "message_id", type = "STRING" },
    { name = "publish_time", type = "TIMESTAMP" },
    { name = "attributes", type = "STRING" },
    # メッセージの項目(proto のフィールド名と同じ名前)
    { name = "event_id", type = "STRING" },
    { name = "event_time", type = "TIMESTAMP" }, # proto では int64(マイクロ秒). 書けるかは apply で確かめる
    { name = "src_ip", type = "STRING" },
    { name = "dst_ip", type = "STRING" },
    { name = "src_port", type = "INTEGER" },
    { name = "dst_port", type = "INTEGER" },
    { name = "protocol", type = "INTEGER" },
    { name = "bytes", type = "INTEGER" },
    { name = "ecn_marked", type = "INTEGER" },
    { name = "cnp_count", type = "INTEGER" },
    { name = "queue_depth", type = "INTEGER" },
    { name = "host_id", type = "STRING" },
    { name = "switch_id", type = "STRING" },
    { name = "flow_id", type = "STRING" },
    { name = "schema_version", type = "INTEGER" },
  ])
}
