resource "google_folder" "this" {
  for_each            = toset(["bootstrap", "platform", "data", "devtools", "external"])
  display_name        = each.key
  parent              = "organizations/${var.org_id}"
  deletion_protection = false   # X10 で全部消すかどうかで決める
}
