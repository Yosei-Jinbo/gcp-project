# S1 のスキーマ. 正本の .proto をそのまま読み, 定義を 2 か所に書かない(D1-R7)
resource "google_pubsub_schema" "s1" {
  project    = local.proc
  name       = "s1-flow-record"
  type       = "PROTOCOL_BUFFER"
  definition = file("${path.module}/../../schemas/s1/flow_record_v1.proto")
}
