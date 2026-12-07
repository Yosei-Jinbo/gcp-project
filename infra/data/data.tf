# bootstrap 層の出力(プロジェクト ID と番号)を読む. ID を直書きしない(P2)
data "terraform_remote_state" "bootstrap" {
  backend = "gcs"
  config  = { bucket = "gtp-seed-aoyc-tfstate", prefix = "bootstrap" }
}
