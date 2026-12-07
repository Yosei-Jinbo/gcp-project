locals {
  projects = data.terraform_remote_state.bootstrap.outputs.project_ids
  numbers  = data.terraform_remote_state.bootstrap.outputs.project_numbers
  proc     = local.projects["data-proc"]
  lake     = local.projects["data-lake"]
  location = "asia-northeast1"

  # Pub/Sub のサービスエージェント(Google が管理する Pub/Sub 自身の ID). 名前はプロジェクト番号から決まる
  pubsub_agent = "service-${local.numbers["data-proc"]}@gcp-sa-pubsub.iam.gserviceaccount.com"
}
