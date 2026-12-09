# 外部 IP のない VM に入る道は, IAP 経由の SSH だけにする(Day 05).
# vpc-host には, ほかに受信を許すルールがない. 受信は暗黙のルールですべて拒否される.
# N9(Day 15)でファイアウォールポリシーに移し, 対象をタグから VM の SA に変える.
resource "google_compute_firewall" "allow_iap_ssh" {
  project       = local.host_project
  name          = "allow-iap-ssh"
  network       = google_compute_network.host.id
  description   = "SSH from IAP TCP forwarding (Day 05, generator VM)"
  direction     = "INGRESS"
  priority      = 1000
  source_ranges = ["35.235.240.0/20"] # IAP の TCP 転送の送信元(Google が決めた範囲)
  target_tags   = ["iap-ssh"]         # このタグをつけた VM だけ. PR-C の VM に付ける

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
}
