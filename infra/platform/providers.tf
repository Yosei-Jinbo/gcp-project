provider "google" {
  region                = "asia-northeast1"
  billing_project       = "gtp-platform-aoyc" # compute と iam が有効. CI の SA はここの serviceUsageConsumer を持つ(PR-B)
  user_project_override = true
  default_labels        = { env = "prod", part = "p1", system = "platform", managed-by = "terraform" }
}
