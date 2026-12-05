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
