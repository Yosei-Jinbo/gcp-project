# 生成器の VM の SA. VM を消しても残す(常設). data 層がトピックの publisher を付ける(PR-C2).
# 方式 B: sa-generator を借りず, この SA に直接 publish の権限を付ける(worklog 2026-12-09)
resource "google_service_account" "generator_vm" {
  project      = local.platform
  account_id   = "sa-generator-vm"
  display_name = "S1 生成器の VM(publish だけ). Day 07 で external の onprem-vm に置き換える"
}

# SA 付きの VM に OS Login で入るには, その SA の serviceAccountUser が要る(docs/security.md).
# プロジェクト全体ではなく, この SA の単位で付ける
resource "google_service_account_iam_member" "generator_vm_user" {
  service_account_id = google_service_account.generator_vm.name
  role               = "roles/iam.serviceAccountUser"
  member             = "group:gcp-data-engineers@gtpyard.com"
}

resource "google_compute_instance" "generator" {
  count        = var.enable_generator_vm ? 1 : 0
  project      = local.platform
  name         = "vm-generator"
  zone         = local.zone
  machine_type = "e2-micro"  # 10 分ぶんのイベント(数百件)を送るだけなので最小でよい
  tags         = ["iap-ssh"] # network 層の allow-iap-ssh の対象
  labels = {
    component   = "generator"
    data-source = "s1"
    owner       = "self"
    cost-center = "shared"
    ephemeral   = "true" # 毎日の破棄の対象(C4-R2)
  }

  boot_disk {
    initialize_params {
      image = "debian-cloud/debian-12"
      size  = 10
      type  = "pd-balanced"
    }
  }

  network_interface {
    subnetwork = local.subnets["snet-tyo-general"].self_link # net-host のサブネット(Shared VPC)
    # access_config を書かない = 外部 IP なし. 組織ポリシーでも禁止している
  }

  service_account {
    email  = google_service_account.generator_vm.email
    scopes = ["cloud-platform"] # 権限は IAM で絞る. スコープは広くしておく
  }

  metadata = {
    enable-oslogin = "TRUE" # 組織ポリシーでも必須. ここにも明示しておく
  }

  shielded_instance_config {
    enable_secure_boot = true
  }

  allow_stopping_for_update = true
}
