locals {
  projects = data.terraform_remote_state.bootstrap.outputs.project_ids
  platform = local.projects["platform"]
  subnets  = data.terraform_remote_state.network.outputs.subnets
  zone     = "asia-northeast1-a"
}
