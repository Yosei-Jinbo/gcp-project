# storage.tf
resource "google_storage_bucket" "tfstate" {
  project                     = "gtp-seed-aoyc"
  name                        = "gtp-seed-aoyc-tfstate"
  location                    = "ASIA-NORTHEAST1"
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  versioning { enabled = true }
  lifecycle_rule {                            # P2-R1: 古い版を何世代残すか
    condition {
      num_newer_versions = 10
      with_state         = "ARCHIVED"
    }
    action { type = "Delete" }
  }
}
