# CI 用 SA のロール(P2-R6, P3-R4). 最初の候補.　やりたいこと: 借りた SA で何ができるかを決める
locals {
    ci_project_ids = merge(
        { seed = module.seed.project_id },
        { for k, m in module.project : k => m.project_id },
    )

    # 組織に付けるロール
    ci_org_roles = {
        plan = ["roles/viewer", "roles/iam.securityReviewer", "roles/orgpolicy.policyViewer",
                "roles/resourcemanager.folderViewer"] # viewer(基本ロール)にはフォルダの権限がない
        bootstrap = [
            "roles/resourcemanager.folderAdmin", "roles/resourcemanager.projectCreator",
            "roles/orgpolicy.policyAdmin", "roles/serviceusage.serviceUsageAdmin",
            "roles/iam.serviceAccountAdmin",
            "roles/iam.securityAdmin", # 他の SA にロールを付ける. 実質的に組織の最上位の権限
        ]
        network = ["roles/compute.xpnAdmin"] # ホスト(platform)とサービス(data)のフォルダが違うので組織に付ける
    }

    # プロジェクトにつけるロール (SA => { プロジェクト => [ロール] })
    ci_project_roles = {
        bootstrap = {
            seed = ["roles/iam.workloadIdentityPoolAdmin", "roles/storage.admin", "roles/pubsub.admin"]
        }
        network = {
            net-host = ["roles/compute.networkAdmin", "roles/resourcemanager.projectIamAdmin",
                        "roles/compute.securityAdmin"] # ファイアウォールのルール. networkAdmin には含まれない
        }
        platform = {
            platform = ["roles/compute.instanceAdmin.v1", # VM を作る
                        "roles/iam.serviceAccountAdmin",  # VM 用の SA を作り, その SA の IAM を設定する
                        "roles/iam.serviceAccountUser"]   # その SA を VM に付ける
        }
        data = {
            data-proc = ["roles/pubsub.admin", "roles/iam.serviceAccountAdmin", "roles/iam.serviceAccountUser"]
            data-lake = ["roles/bigquery.admin"]
        }
    }

    # 課金アカウントにつけるロール
    ci_billing_roles = {
        plan = ["roles/billing.viewer"]
        bootstrap = ["roles/billing.user", "roles/billing.costsManager"]
    }

    # 状態パケットにつけるロール
    ci_state_roles = {
        plan = "roles/storage.objectViewer" # 読むだけ
        network = "roles/storage.objectUser" # 読み書き
        platform = "roles/storage.objectUser"
        data = "roles/storage.objectUser"
    }

    # providers の billing_project(quota project)に使うプロジェクト
    ci_quota_projects = ["seed", "net-host", "platform", "data-proc"] # platform: platform 層の quota project

    # for_each 用に「SA とロール」の組へ平らにする
    ci_org_bindings = merge([
        for sa, roles in local.ci_org_roles : { for r in roles : "${sa} ${r}" => { sa = sa, role = r } }
    ]...)
    ci_project_bindings = merge(flatten([
        for sa, by_project in local.ci_project_roles : [
        for p, roles in by_project : { for r in roles : "${sa} ${p} ${r}" => { sa = sa, project = p, role = r } }
        ]
    ])...)
    ci_billing_bindings = merge([
        for sa, roles in local.ci_billing_roles : { for r in roles : "${sa} ${r}" => { sa = sa, role = r } }
    ]...)
    ci_quota_bindings = {
        for pair in setproduct(local.ci_sas, local.ci_quota_projects) :
        "${pair[0]} ${pair[1]}" => { sa = pair[0], project = pair[1] }
    }
}

resource "google_organization_iam_member" "ci" {
  for_each = local.ci_org_bindings
  org_id   = var.org_id
  role     = each.value.role
  member   = google_service_account.ci[each.value.sa].member
}

resource "google_project_iam_member" "ci" {
  for_each = local.ci_project_bindings
  project  = local.ci_project_ids[each.value.project]
  role     = each.value.role
  member   = google_service_account.ci[each.value.sa].member
}

resource "google_project_iam_member" "ci_quota" {
  for_each = local.ci_quota_bindings
  project  = local.ci_project_ids[each.value.project]
  role     = "roles/serviceusage.serviceUsageConsumer"
  member   = google_service_account.ci[each.value.sa].member
}

resource "google_billing_account_iam_member" "ci" {
  for_each           = local.ci_billing_bindings
  billing_account_id = var.billing_account
  role               = each.value.role
  member             = google_service_account.ci[each.value.sa].member
}

resource "google_storage_bucket_iam_member" "ci_state" {
  for_each = local.ci_state_roles
  bucket   = google_storage_bucket.tfstate.name
  role     = each.value
  member   = google_service_account.ci[each.key].member
}