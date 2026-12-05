# 予算通知の送り先. 予算が Google の SA(billing-budget-alert@system.gserviceaccount.com)にトピックの権限を付ける.
# その IAM は Terraform で管理しない(google_pubsub_topic_iam_policy を書くと消える).
resource "google_pubsub_topic" "budget_alerts" {
  project         = "gtp-seed-aoyc"
  name            = "budget-alerts"
  deletion_policy = "DELETE"
}

# 月額予算 30,000 JPY. 2026-12-03 に gcloud で作り, 2026-12-05 に取り込んだ.
resource "google_billing_budget" "monthly" {
  billing_account = var.billing_account
  deletion_policy = "DELETE"
  display_name    = "monthly"

  all_updates_rule {
    disable_default_iam_recipients   = false # 課金アカウント管理者にメールを送る
    enable_project_level_recipients  = false
    monitoring_notification_channels = []
    pubsub_topic                     = google_pubsub_topic.budget_alerts.id
    schema_version                   = "1.0"
  }

  amount {
    specified_amount {
      currency_code = "JPY"
      nanos         = 0
      units         = "30000"
    }
  }

  budget_filter {
    calendar_period        = "MONTH"
    credit_types           = []
    credit_types_treatment = "INCLUDE_ALL_CREDITS"
    labels                 = {}
    projects               = []
    resource_ancestors     = []
    services               = []
    subaccounts            = []
  }

  threshold_rules {
    spend_basis       = "CURRENT_SPEND"
    threshold_percent = 0.5
  }
  threshold_rules {
    spend_basis       = "CURRENT_SPEND"
    threshold_percent = 0.8
  }
  threshold_rules {
    spend_basis       = "CURRENT_SPEND"
    threshold_percent = 1
  }
  threshold_rules {
    spend_basis       = "FORECASTED_SPEND"
    threshold_percent = 1
  }
}
