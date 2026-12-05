# versions.tf
terraform {
  required_version = "~> 1.17"               # .terraform-version (1.17.3) に合わせる
  required_providers {
    google      = { source = "hashicorp/google",      version = "~> 7.0" }
    google-beta = { source = "hashicorp/google-beta", version = "~> 7.0" }
  } 
  # プロバイダは、Terraform が GCP の API を呼ぶためのプラグイン
  
  # backend は、状態ファイル(terraform.tfstate)をどこに置くかの設定です
  # ここは最初コメントアウト(ローカル状態で始める)
  # コメントを外して, GCS(Google Cloud Storage)へ移動させる
  backend "gcs" {
    bucket = "gtp-seed-aoyc-tfstate"
    prefix = "bootstrap"
  }
}
