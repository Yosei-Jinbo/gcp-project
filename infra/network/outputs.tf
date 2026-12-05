# platform 層(GKE)と data 層(Dataflow)が読む(N2-R7)
output "network_self_link" {
  value = google_compute_network.host.self_link
}
output "subnets" {
  value = { for k, s in google_compute_subnetwork.host : k => {
    self_link        = s.self_link
    region           = s.region
    secondary_ranges = [for r in s.secondary_ip_range : r.range_name]
  } }
}
