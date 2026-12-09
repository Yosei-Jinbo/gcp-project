# net-host をホストにする
resource "google_compute_shared_vpc_host_project" "host" {
  project = local.host_project
}

# platform と data-proc だけを関連付ける(N2-R1). data-lake, devtools, external は関連付けない
resource "google_compute_shared_vpc_service_project" "service" {
  for_each        = toset(["platform", "data-proc"])
  host_project    = google_compute_shared_vpc_host_project.host.project
  service_project = local.projects[each.key]
}

# サブネット単位で networkUser を付ける(N2-R2). プロジェクト単位には付けない
locals {
  agents = data.terraform_remote_state.bootstrap.outputs.service_agents
  ci_sas = data.terraform_remote_state.bootstrap.outputs.ci_service_accounts # platform は 2026-12-09 に増えた
  subnet_users = {
    "snet-tyo-gke gke"           = { subnet = "snet-tyo-gke", member = "serviceAccount:${local.agents.gke_platform}" }
    "snet-tyo-gke cloudservices" = { subnet = "snet-tyo-gke", member = "serviceAccount:${local.agents.cloudservices_platform}" }
    "snet-tyo-dataflow dataflow" = { subnet = "snet-tyo-dataflow", member = "serviceAccount:${local.agents.dataflow_data_proc}" }
    # Dataflow ワーカーの SA は P5(Day 08)で作ってから足す
    # 生成器の VM を作る主体(Day 05). NIC をつなぐときに subnetworks.use を確かめられる. VM 自身の SA には要らない
    "snet-tyo-general tf-platform" = { subnet = "snet-tyo-general", member = "serviceAccount:${local.ci_sas.platform}" }
  }
}

resource "google_compute_subnetwork_iam_member" "network_user" {
  for_each   = local.subnet_users
  project    = local.host_project
  region     = google_compute_subnetwork.host[each.value.subnet].region
  subnetwork = google_compute_subnetwork.host[each.value.subnet].name
  role       = "roles/compute.networkUser"
  member     = each.value.member
}

# GKE がホスト側のファイアウォールや経路を読む(N2-R3).
# ファイアウォールの自動作成(compute.securityAdmin)は与えない. 必要なルールは N9 のポリシーで作る
resource "google_project_iam_member" "gke_host_agent" {
  project = local.host_project
  role    = "roles/container.hostServiceAgentUser"
  member  = "serviceAccount:${local.agents.gke_platform}"
}
