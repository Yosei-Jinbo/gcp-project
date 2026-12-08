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
    snet-tyo-dataflow = { # Dataflow ワーカー(Day 08〜)
      region    = "asia-northeast1"
      cidr      = "10.10.4.0/22"
      secondary = {}
    }
    snet-tyo-general = { # 検証用 VM, DNS の受信, Cloud SQL の PSC(Day 05 の生成器の VM もここ)
      region    = "asia-northeast1"
      cidr      = "10.10.8.0/24"
      secondary = {}
    }
    # 残り(proxy, psc-nat, 大阪)は使う日に足す
  }
}
