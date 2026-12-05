# docs/ip-plan.md の値を写す(N1-R10). 範囲を変えるときは ip-plan.md を先に直す
locals {
  projects     = data.terraform_remote_state.bootstrap.outputs.project_ids
  host_project = local.projects["net-host"]

  subnets = {
    snet-tyo-gke = {
      region    = "asia-northeast1"
      cidr      = "10.10.0.0/22"
      secondary = { pods = "10.20.0.0/18", services = "10.30.0.0/20" }
    }
    # 残りのサブネットは後日ここに足す
  }
}
