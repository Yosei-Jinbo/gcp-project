# infra/modules/project/outputs.tf
output "project_id" { value = google_project.this.project_id }
output "project_number" { value = google_project.this.number }
