# bootstrap 層の出力(プロジェクト ID)と network 層の出力(サブネット)を読む. ID を直書きしない(P2)
data "terraform_remote_state" "bootstrap" {
  backend = "gcs"
  config  = { bucket = "gtp-seed-aoyc-tfstate", prefix = "bootstrap" }
}

data "terraform_remote_state" "network" {
  backend = "gcs"
  config  = { bucket = "gtp-seed-aoyc-tfstate", prefix = "network" }
}
