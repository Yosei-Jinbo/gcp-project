# infra/modules/project/variables.tf
variable "project_id" { type = string }
variable "name" { type = string }
variable "folder_id" { type = string }
variable "billing_account" { type = string }
variable "labels" {
  type    = map(string)
  default = {}
}
variable "activate_apis" {
  type    = list(string)
  default = []
}
variable "deletion_policy" {
  type    = string
  default = "DELETE"
}
