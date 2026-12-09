# 使う日だけ作るリソースのフラグ(tasks/00-common/04-cost-management.md の C4). 既定は作らない
variable "enable_generator_vm" {
  description = "生成器の VM を作るか"
  type        = bool
  default     = false
}
