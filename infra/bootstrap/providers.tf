# providers.tf
provider "google" {
  region                = "asia-northeast1"
  billing_project       = "gtp-seed-aoyc"    # Budgets API などは quota project を要求する
  user_project_override = true
  default_labels = { env = "prod", part = "p1", system = "platform" }  # R8 の必須ラベル
}
