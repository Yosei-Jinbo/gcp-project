# 組織ポリシー(P4). 組織に付け, 下で上書きしない(P4-R1). 例外は org_policy_exceptions.tf に置く.
# 方針は docs/worklog.md 2026-12-08「P4 組織ポリシーの調査と方針」, 判断は ADR-0105.
locals {
  org = "organizations/${var.org_id}"
}

# ===== 新しく作る =====

# VM の外部 IP 禁止
resource "google_org_policy_policy" "vm_external_ip" {
  name   = "${local.org}/policies/compute.vmExternalIpAccess"
  parent = local.org
  spec {
    rules { deny_all = "TRUE" }
  }
}

# default ネットワークを作らない. devtools と external の課金を付ける前に効かせる
resource "google_org_policy_policy" "skip_default_network" {
  name   = "${local.org}/policies/compute.skipDefaultNetworkCreation"
  parent = local.org
  spec {
    rules { enforce = "TRUE" }
  }
}

# VM へのログインは OS Login だけ
resource "google_org_policy_policy" "require_os_login" {
  name   = "${local.org}/policies/compute.requireOsLogin"
  parent = local.org
  spec {
    rules { enforce = "TRUE" }
  }
}

# ロケーションを東京と大阪に限る.
# この制約はドライラン(dry_run_spec)に対応していない(2026-12-08, Error 400). そのまま強制する.
# 既存のリソースには効かない. これから作るもので拒否されたら, 理由を書いて例外か許可値を足す(ADR-0105)
resource "google_org_policy_policy" "resource_locations" {
  name   = "${local.org}/policies/gcp.resourceLocations"
  parent = local.org
  spec {
    rules {
      values {
        allowed_values = ["in:asia-northeast1-locations", "in:asia-northeast2-locations"]
      }
    }
  }
}

# ===== 組織に最初からあったものを取り込む(imports.tf) =====

# SA 鍵の作成禁止. 要件の旧版(iam.disableServiceAccountKeyCreation)ではなく managed 版
resource "google_org_policy_policy" "sa_key_creation" {
  name   = "${local.org}/policies/iam.managed.disableServiceAccountKeyCreation"
  parent = local.org
  spec {
    rules { enforce = "TRUE" }
  }
}

# バケットは均一なアクセス制御だけ
resource "google_org_policy_policy" "uniform_bucket_access" {
  name   = "${local.org}/policies/storage.uniformBucketLevelAccess"
  parent = local.org
  spec {
    rules { enforce = "TRUE" }
  }
}

# 外部で作った鍵のアップロード禁止(P4-R3)
resource "google_org_policy_policy" "sa_key_upload" {
  name   = "${local.org}/policies/iam.disableServiceAccountKeyUpload"
  parent = local.org
  spec {
    rules { enforce = "TRUE" }
  }
}

# 既定の SA に編集者を自動で付けない(P4-R4)
resource "google_org_policy_policy" "no_default_sa_grants" {
  name   = "${local.org}/policies/iam.automaticIamGrantsForDefaultServiceAccounts"
  parent = local.org
  spec {
    rules { enforce = "TRUE" }
  }
}

# IAM で権限を付けられるのは, この組織(お客様 ID C01mflkue)の ID だけ
resource "google_org_policy_policy" "allowed_member_domains" {
  name   = "${local.org}/policies/iam.allowedPolicyMemberDomains"
  parent = local.org
  spec {
    rules {
      values { allowed_values = ["C01mflkue"] }
    }
  }
}

# パラメータのある2つ(compute.managed.restrictProtocolForwardingCreationForTypes,
# essentialcontacts.managed.allowedContactDomains)は, describe で中身を見てから足す
