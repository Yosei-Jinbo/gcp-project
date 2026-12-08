# 後続の層(network, platform, data)が terraform_remote_state で読む
output "project_ids" {
  value = merge({ seed = module.seed.project_id }, { for k, m in module.project : k => m.project_id })
}
output "project_numbers" {
  value = merge({ seed = module.seed.project_number }, { for k, m in module.project : k => m.project_number })
}

# workflow の workload_identity_provider に書く値
output "wif_provider" {
  value = google_iam_workload_identity_pool_provider.github.name
}
# workflow の service_account に書く値
output "ci_service_accounts" {
  value = { for k, sa in google_service_account.ci : k => sa.email }
}

# network 層が Shared VPC の権限を付けるときに読む(N2-R2, R3)
output "service_agents" {
  value = {
    gke_platform           = google_project_service_identity.gke.email
    dataflow_data_proc     = google_project_service_identity.dataflow.email
    cloudservices_platform = "${module.project["platform"].project_number}@cloudservices.gserviceaccount.com" # 常にある
  }
}
