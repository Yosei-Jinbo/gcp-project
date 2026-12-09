# GitHub Actions が鍵なしで GCP を操作する入口(P3). 仕組みは docs/CICD.md を参照
locals {
    github_repo = "Yosei-Jinbo/gcp-project"
    github_repo_id = "1481754003"
    github_owner_id = "125515547"

    apply_layers = ["bootstrap", "network", "platform", "data"] # platform 層は Day 05 から(生成器の VM)
    ci_sas = concat(["plan"], local.apply_layers) # SA
}

# Githubから来るIDの入れ物
resource "google_iam_workload_identity_pool" "github" {
    project = module.seed.project_id
    workload_identity_pool_id = "github"
    display_name = "GitHub Actions"
}

# プロバイダ：GitHubの証明書を, どの条件で信じるか
resource "google_iam_workload_identity_pool_provider" "github" {
    project = module.seed.project_id
    workload_identity_pool_id = google_iam_workload_identity_pool.github.workload_identity_pool_id
    workload_identity_pool_provider_id = "github"
    display_name = "GitHub OIDC"

    # 証明書の項目をGCP側の属性に移す(この条件に限る)
    attribute_mapping = {
        "google.subject" = "assertion.sub"
        "attribute.repository" = "assertion.repository"
        "attribute.repository_owner" = "assertion.repository_owner"
        "attribute.ref" = "assertion.ref"
        "attribute.event_name" = "assertion.event_name"
        "attribute.repo_ref" = "assertion.repository + '@' + assertion.ref" # apply用のSAをリポジトリとrefの両方で絞る
    }

    # それ以外の条件
    attribute_condition = "assertion.repository_owner_id == '${local.github_owner_id}' && assertion.repository_id == '${local.github_repo_id}'"

    oidc {
        issuer_uri = "https://token.actions.githubusercontent.com"
    }
}

# CI用のSA. planは全ての層で一つであり, applyは各層ごとに一つずつ持つ
resource "google_service_account" "ci" {
    for_each = toset(local.ci_sas)
    project = module.seed.project_id
    account_id = "sa-tf-${each.key}"
    display_name = each.key == "plan" ? "CI: 全層の plan(閲覧だけ)" : "CI: ${each.key} 層の apply"
}

# Plan用：このリポジトリなら, どの ref(PR を含む)からでも借りられる
resource "google_service_account_iam_member" "plan_wif" {
    service_account_id = google_service_account.ci["plan"].name
    role = "roles/iam.workloadIdentityUser"
    member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.repository/${local.github_repo}"
}

# apply用：このリポジトリの main からだけ借りられる(P3-R4)
resource "google_service_account_iam_member" "apply_wif" {
    for_each = toset(local.apply_layers)
    service_account_id = google_service_account.ci[each.key].name
    role = "roles/iam.workloadIdentityUser"
    member = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.repo_ref/${local.github_repo}@refs/heads/main"
}