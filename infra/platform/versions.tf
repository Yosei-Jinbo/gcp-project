terraform {
  required_version = "~> 1.17"
  required_providers {
    google = { source = "hashicorp/google", version = "~> 7.0" }
  }
  backend "gcs" {
    bucket = "gtp-seed-aoyc-tfstate"
    prefix = "platform"
  }
}
