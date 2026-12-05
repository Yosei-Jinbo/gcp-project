resource "google_compute_network" "host" {
  project                 = local.host_project
  name                    = "vpc-host"
  auto_create_subnetworks = false    # カスタムモード. サブネットは自分で決める
  routing_mode            = "GLOBAL" # 大阪のサブネットも東京の Cloud Router の経路を使う(N2-R6)
}

resource "google_compute_subnetwork" "host" {
  for_each                 = local.subnets
  project                  = local.host_project
  name                     = each.key
  network                  = google_compute_network.host.id
  region                   = each.value.region
  ip_cidr_range            = each.value.cidr
  private_ip_google_access = true # 外部 IP なしで Google API に届く(N2-R5)

  dynamic "secondary_ip_range" {
    for_each = each.value.secondary
    content {
      range_name    = secondary_ip_range.key # pods / services. GKE が名前で参照する
      ip_cidr_range = secondary_ip_range.value
    }
  }
}
