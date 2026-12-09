# data 層が読む(PR-C2)
output "generator_vm_sa" {
  value = google_service_account.generator_vm.email
}

# VM を作っていないときは null
output "generator_vm_name" {
  value = one(google_compute_instance.generator[*].name)
}
