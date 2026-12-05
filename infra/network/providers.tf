provider "google" {
  region                = "asia-northeast1"
  billing_project       = "gtp-net-host-aoyc" # seed にすると seed で Compute API が要る(IAM API と同じ問題)
  user_project_override = true
  default_labels        = { env = "prod", part = "p2", system = "network", managed-by = "terraform" }
}
