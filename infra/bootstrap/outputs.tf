# 後続の層(network, platform, data)が terraform_remote_state で読む
output "project_ids" {
  value = merge({ seed = module.seed.project_id }, { for k, m in module.project : k => m.project_id })
}
output "project_numbers" {
  value = merge({ seed = module.seed.project_number }, { for k, m in module.project : k => m.project_number })
}
