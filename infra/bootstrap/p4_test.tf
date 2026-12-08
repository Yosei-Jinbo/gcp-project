# P4 の拒否の確認用(一時的, 2026-12-08). PR-5 で消す.
# ops@ は VM を作る権限がなく, そのままだと IAM で先に拒否され, 組織ポリシーの確認にならない.
resource "google_project_iam_member" "p4_test_instance_admin" {
  project = module.project["net-host"].project_id
  role    = "roles/compute.instanceAdmin.v1"
  member  = "group:gcp-org-admins@gtpyard.com"
}
