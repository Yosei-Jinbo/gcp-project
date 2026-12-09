# bootstrap 層の出力(プロジェクト ID と番号)を読む. ID を直書きしない(P2)
data "terraform_remote_state" "bootstrap" {
  backend = "gcs"
  config  = { bucket = "gtp-seed-aoyc-tfstate", prefix = "bootstrap" }
}

# platform 層の出力(生成器の VM の SA)を読む(PR-C2)
data "terraform_remote_state" "platform" {
  backend = "gcs"
  config  = { bucket = "gtp-seed-aoyc-tfstate", prefix = "platform" }
}
