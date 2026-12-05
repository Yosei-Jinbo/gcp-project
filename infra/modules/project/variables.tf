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
variable "default_service_account_action" {
  description = "既定の Compute Engine SA の扱い. null なら何もしない(compute を有効にしないプロジェクト用)"
  type        = string
  default     = null
  validation {
    condition     = var.default_service_account_action == null || contains(["DISABLE", "DEPRIVILEGE"], coalesce(var.default_service_account_action, "x"))
    error_message = "DISABLE か DEPRIVILEGE か null を指定する."
  }
}
