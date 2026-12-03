# 第1部 プラットフォーム基盤 / 発展

> 出典: gcp-project-all.md 第1部「発展」P11、P12

## このセクションのゴール

任意項目。Config Connector で一部の GCP リソースを Kubernetes のリソースとして管理し、Terraform との責任分界を決める。Privileged Access Manager で data-lake への書き込みを時間制限つきの申請制にする。どちらも第1部の工数25hには含めない。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| P11 | Config Connector | 発展 | 3h | なし(取り組むなら関門3まで) | P7、P5 |
| P12 | Privileged Access Manager | 発展 | 2h | なし(取り組むなら関門3まで) | P5 |

## 前提

- 必須要件(P1〜P10)が関門3の水準で動いている。発展は余った時間でだけ取り組む。

## P11 Config Connector

- 区分: 発展
- 想定工数: 3h
- 関門: なし
- 依存: P7、P5

### 目的

GKE 上のアプリと一緒に、そのアプリが使う GCP リソース(Pub/Sub のトピック)を Kubernetes のマニフェストとして宣言する方式を試す。後半の GitOps(E5)で、アプリとリソースを同じ経路で届ける選択肢になる。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/platform/gke.tf | クラスタの `addons_config.config_connector_config.enabled = true` |
| infra/platform/config_connector_iam.tf | Config Connector 用の GSA と、対象プロジェクトでの最小ロール(`roles/pubsub.admin` を data-proc に) |
| k8s/config-connector/configconnector.yaml | `ConfigConnector` リソース(mode = namespaced か cluster) |
| k8s/config-connector/context.yaml | 名前空間ごとの `ConfigConnectorContext`(namespaced モードの場合) |
| k8s/config-connector/pubsub-topic-sample.yaml | `PubSubTopic`(apiVersion `pubsub.cnrm.cloud.google.com/v1beta1`)と、必要なら `PubSubSubscription` |
| docs/adr/0112-config-connector-boundary.md | Terraform との責任分界 |

### 詳細要件

- [ ] P11-R1 Config Connector をアドオンとして有効にし、Workload Identity で GSA を使う(鍵を使わない)。
- [ ] P11-R2 namespaced モードと cluster モードのどちらにするかを決める。名前空間ごとに別の GSA を使えば、アプリごとに触れるプロジェクトを分けられる。
- [ ] P11-R3 検証用の Pub/Sub トピックを1つ `PubSubTopic` で作る。CMEK(`kmsKeyRef`)とラベルを指定する。
- [ ] P11-R4 Terraform との責任分界を決める。例: 「基盤の共有リソース(S1 のトピック、ネットワーク、IAM)は Terraform、アプリ固有の一時リソースは Config Connector」。同じリソースを両方で管理しない仕組み(ラベルや命名規則、Terraform 側の `lifecycle.ignore_changes` は使わない)を書く。
- [ ] P11-R5 `cnrm.cloud.google.com/deletion-policy: abandon` アノテーションの扱いを決める(マニフェスト削除で GCP リソースを消すか残すか)。
- [ ] P11-R6 VPC Service Controls の境界内のプロジェクトを Config Connector が操作できるかを確かめる(platform から data-proc への API 呼び出しは境界内どうし)。

### 受け入れ基準

- [ ] `kubectl get pubsubtopic -n <ns>` で READY が True。
- [ ] `gcloud pubsub topics describe <topic> --project=<data-proc>` で存在し、ラベル `managed-by=config-connector` などが付いている。
- [ ] マニフェストを変更(ラベル追加)すると GCP 側に反映され、コンソールで変更すると Config Connector が元に戻す。

### 証拠

- docs/evidence/P11-config-connector-topic.txt: kubectl と gcloud の出力
- docs/evidence/P11-reconcile.txt: 手動変更が戻された記録

### 関連する設計判断

- docs/adr/0112-config-connector-boundary.md

### 注意点

- Config Connector のコントローラはクラスタ上で常時動き、ノードのリソースを消費する。Spot の最小構成では足りないことがある。
- 同じトピックを Terraform でも定義すると、互いに上書きし合う。分界を決める前に既存リソースを取り込まない。

## P12 Privileged Access Manager

- 区分: 発展
- 想定工数: 2h
- 関門: なし
- 依存: P5

### 目的

data-lake への書き込みのような強い権限を常時付けず、必要なときだけ申請、承認、時間切れで消える運用にする。X9 の権限の最小化で「常時権限を削る」選択肢になる。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/bootstrap/pam.tf | 資格(entitlement)の定義 |
| docs/runbook.md | 申請と承認の手順 |

GCP 上に作るリソース:

| リソース | Terraform リソース名 |
| --- | --- |
| PAM の資格 | `google_privileged_access_manager_entitlement`(google provider の対応バージョンを確認) |

### 詳細要件

- [ ] P12-R1 data-lake のプロジェクトを対象に、資格を1つ作る。付与するロールは `roles/bigquery.dataEditor` と `roles/storage.objectAdmin`(必要ならデータセット・バケットに条件で絞る)。
- [ ] P12-R2 申請できる主体(`eligible_users`)を管理者グループに限る。
- [ ] P12-R3 最大の付与時間(例: 2時間)と、承認者(`approval_workflow.manual_approvals`)を設定する。申請者と承認者を同じ人にしない設定が可能かを確かめる(1人で課題を進める場合の扱いを書く)。
- [ ] P12-R4 申請理由を必須にし、付与と失効が監査ログに残ることを確かめる。
- [ ] P12-R5 常時付けていた書き込み権限を外し、PAM 経由でだけ得られるようにする。

### 受け入れ基準

- [ ] `gcloud pam grants create --entitlement=<id> --requested-duration=3600s --justification="..." --location=global --project=<data-lake>` で申請でき、承認後に書き込みができる。
- [ ] 付与時間を過ぎると書き込みが `Access Denied` になる。
- [ ] 監査ログに付与と失効のエントリが残る。

### 証拠

- docs/evidence/P12-pam-grant.txt: 申請、承認、失効の記録

### 関連する設計判断

- docs/adr/0113-just-in-time-access.md(任意。0106 への追記でもよい)

### 注意点

- PAM は組織の設定(サービスエージェントへの権限付与)が必要。初回は `gcloud pam check-onboarding-status` で確認する。
- 承認者が自分しかいない場合、自己承認ができない制約に当たる。検証用にもう1人のユーザーを Cloud Identity に作る。
