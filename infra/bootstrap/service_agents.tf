# Shared VPC のサブネットを使わせる相手(N2). network 層が outputs から読んで権限を付ける.
# エージェントを作るのは platform / data-proc への操作なので, sa-tf-network ではなく bootstrap 層で作る.
# 説明は docs/GCP.md の「サービスエージェントについて」.
resource "google_project_service_identity" "gke" {
  provider = google-beta
  project  = module.project["platform"].project_id
  service  = "container.googleapis.com" # service-<番号>@container-engine-robot.iam.gserviceaccount.com
}

resource "google_project_service_identity" "dataflow" {
  provider = google-beta
  project  = module.project["data-proc"].project_id
  service  = "dataflow.googleapis.com" # service-<番号>@dataflow-service-producer-prod.iam.gserviceaccount.com
}
