import {
  to = module.seed.google_project.this
  id = "gtp-seed-aoyc"
}

import {
  to = google_billing_budget.monthly
  id = "billingAccounts/013113-E878D8-5A9308/budgets/4749153b-ada7-4f7c-b1af-8d5f6d4664a1"
}

import {
  to = google_pubsub_topic.budget_alerts
  id = "projects/gtp-seed-aoyc/topics/budget-alerts"
}

# 組織に最初からあった組織ポリシーを取り込む(P4, 2026-12-08)
import {
  to = google_org_policy_policy.sa_key_creation
  id = "organizations/119542581867/policies/iam.managed.disableServiceAccountKeyCreation"
}
import {
  to = google_org_policy_policy.uniform_bucket_access
  id = "organizations/119542581867/policies/storage.uniformBucketLevelAccess"
}
import {
  to = google_org_policy_policy.sa_key_upload
  id = "organizations/119542581867/policies/iam.disableServiceAccountKeyUpload"
}
import {
  to = google_org_policy_policy.no_default_sa_grants
  id = "organizations/119542581867/policies/iam.automaticIamGrantsForDefaultServiceAccounts"
}
import {
  to = google_org_policy_policy.allowed_member_domains
  id = "organizations/119542581867/policies/iam.allowedPolicyMemberDomains"
}
