# 第5部 開発基盤の自動化 / エージェントの実行基盤

> 出典: gcp-project-all.md 第5部「エージェントの実行基盤」E12〜E16

## このセクションのゴール

Issue にラベルを付けると、既存のコーディングエージェントが devtools の GKE で使い捨ての gVisor サンドボックスに起動し、テストを通した PR を開く。エージェントが触れるのは対象リポジトリ、モデルの API、パッケージレジストリだけで、データ基盤の境界には届かない。作業ごとの費用は上限で止まり、全操作が S6 として分析基盤に流れる。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| E12 | 実行環境 | 必須 | 4h | 7(2027-03-15) | P1、P5、N9、N10、E4 |
| E13 | 自作オペレータ | 必須 | 8h | 7(2027-03-15) | E12 |
| E14 | 権限の封じ込め | 必須 | 4h | 7(2027-03-15) | E1、E12、E13、N11 |
| E15 | モデルの呼び出し | 必須 | 2h | 7(2027-03-15) | E12、E13 |
| E16 | 記録 | 必須 | 2h | 7(2027-03-15) | E13、E15、N11、D17 |

## 前提

- devtools プロジェクトが境界の外にある(00-common/03-global-rules.md)。
- 使うモデルとエージェント本体を決めている(00-common/01-prerequisites.md「モデルの API」)。エージェントは既存のもの(CLI 型のコーディングエージェント)を使い、自作しない。
- E4 の供給網で、エージェントのイメージとオペレータのイメージを署名できる。

## 全体の流れ

```
GitHub Issue にラベル "agent:run"
  └→ GitHub App の Webhook → 受信口(Cloud Run、devtools)→ 署名検証
       └→ Pub/Sub トピック agent-tasks(devtools)
            └→ ディスパッチャ(devtools GKE)が AgentTask を作成
                 └→ 自作オペレータが調停: 短命トークン発行 → 隔離 Pod(gVisor)起動 → 期限・再試行・同時実行数を管理
                      └→ エージェントがブランチに push → PR を開く → E2/E3/E4/E6 の必須チェック → 人の承認
                 └→ 全操作を S6 として Pub/Sub(agent-logs)→ BigQuery(境界内、N11 の上りルール)
```

---

## E12 実行環境

- 区分: 必須
- 想定工数: 4h
- 関門: 7(2027-03-15)
- 依存: P1、P5、N9、N10、E4

### 目的

エージェントの作業1件ごとに、他の作業とも基盤ともつながらない使い捨ての環境を用意する。後半合格条件「エージェントの一周」の土台。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/devtools/gke.tf | devtools の GKE クラスタ(限定公開、Dataplane V2、Workload Identity、Binary Authorization) |
| infra/devtools/nodepools.tf | 通常ノードプール(オペレータ、Renovate)とサンドボックスノードプール(gVisor、Spot、0台から) |
| infra/devtools/network.tf | devtools の VPC、サブネット、Cloud NAT(または Secure Web Proxy、E14) |
| infra/devtools/webhook.tf | Webhook の受信口(Cloud Run)、Pub/Sub トピック `agent-tasks` |
| agents/webhook-receiver/ | Webhook の受信口(Go)。署名検証、ラベルの判定、Pub/Sub への publish |
| agents/dispatcher/ | Pub/Sub を購読して AgentTask を作る小さなプロセス(オペレータに含めてもよい) |
| agents/sandbox-image/ | エージェントの実行イメージ(E17 のワークステーションと同じ定義から作る) |
| docs/adr/0510-agent-isolation.md | gVisor を選ぶ理由 |

GCP 上に作るリソース: `google_container_cluster`(devtools)、`google_container_node_pool` ×2、`google_cloud_run_v2_service`、`google_pubsub_topic`(`agent-tasks`、デッドレター付き)、`google_pubsub_subscription`。

### 詳細要件

- [ ] E12-R1 devtools に専用の GKE Standard クラスタを作る。限定公開ノード、外部IPなし、Dataplane V2、Workload Identity 連携、Binary Authorization(E4-R8)、Shielded Nodes を有効にする。devtools は Shared VPC に参加させず、独自の VPC を持たせる(データ基盤とネットワーク的に切り離すため)。
- [ ] E12-R2 サンドボックス用ノードプールを作る。`sandbox_config { sandbox_type = "gvisor" }`、Spot VM、オートスケール 0〜N(N は E13 の同時実行上限に合わせる)、テイント `sandbox.gke.io/runtime=gvisor:NoSchedule`、イメージストリーミング有効。オペレータなどの常駐 Pod は通常ノードプールに置く。
- [ ] E12-R3 エージェントの Pod は `runtimeClassName: gvisor` を必須にし、`securityContext` で非 root、`readOnlyRootFilesystem`(作業ディレクトリは `emptyDir`)、`allowPrivilegeEscalation: false`、全ケーパビリティを削除する。Pod Security Admission を `restricted` にする。
- [ ] E12-R4 Webhook の受信口を Cloud Run に置く。GitHub App の Webhook シークレットで `X-Hub-Signature-256` を検証し、`issues.labeled` でラベルが `agent:run` のものだけを受け付ける。Issue の番号、リポジトリ、本文のハッシュ、ラベルを付けた人を Pub/Sub に publish する。受信口のサービスアカウントは publish 権限だけを持つ。
- [ ] E12-R5 ラベルを付けられる人を制限する。ラベルを付けた人がリポジトリの書き込み権限を持つかを受信口で GitHub API に問い合わせ、持たなければ捨てる。
- [ ] E12-R6 S7(GitHub イベント)も同じ受信口で受け、別トピック `github-events` に publish する(E18 と共有)。
- [ ] E12-R7 作業がないときはサンドボックスのノードが0台になることを確かめる。

### 受け入れ基準

- [ ] `kubectl get nodes -l cloud.google.com/gke-sandbox=true` のノードが、作業がないときは0台。
- [ ] エージェントの Pod で `dmesg` などを実行すると gVisor のカーネル(`Starting gVisor...`)が見える。
- [ ] 署名の合わない Webhook や、`agent:run` 以外のラベルは捨てられる(受信口のログ)。
- [ ] 書き込み権限のない人が付けたラベルでは起動しない。

### 証拠

- docs/evidence/E12-gvisor.txt: Pod 内で gVisor を確認した出力
- docs/evidence/E12-scale-to-zero.txt: ノード数0の確認

### 関連する設計判断

- docs/adr/0510-agent-isolation.md(10-design-decisions.md の判断3)

### 注意点

- gVisor のノードプールでは使えない機能がある(一部の syscall、ホストパス、特権コンテナ)。エージェントが使うツール(git、言語ランタイム、テスト)が動くかを最初に確かめる。
- Cloud Run の受信口は公開エンドポイントになる。署名検証を必ず先に行い、Cloud Armor を付けるかを判断する。

---

## E13 自作オペレータ

- 区分: 必須
- 想定工数: 8h
- 関門: 7(2027-03-15)
- 依存: E12

### 目的

エージェントの作業1件を Kubernetes のカスタムリソース `AgentTask` として表し、隔離 Pod、短命の認証情報、実行期限、再試行、同時実行数の上限を宣言的に管理する。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| agents/operator/ | kubebuilder で作った Go のプロジェクト(`controller-runtime`) |
| agents/operator/api/v1alpha1/agenttask_types.go | CRD の型 |
| agents/operator/internal/controller/agenttask_controller.go | 調停ロジック |
| agents/operator/internal/controller/*_test.go | envtest による調停のテスト |
| agents/operator/config/ | CRD、RBAC、Deployment のマニフェスト(GitOps で配る) |

### CRD のスキーマ案

```yaml
apiVersion: agents.example.dev/v1alpha1
kind: AgentTask
metadata:
  name: issue-123-a1b2
  namespace: agent-tasks
spec:
  repository: org/gcp-platform        # 対象リポジトリ(1つだけ)
  issueNumber: 123
  baseRef: main
  prompt: "Issue 本文から作った指示"     # または ConfigMap 参照
  image: asia-northeast1-docker.pkg.dev/.../agent@sha256:...   # ダイジェスト必須
  model: <モデルID>
  timeout: 45m                        # 実行期限(activeDeadlineSeconds に変換)
  maxRetries: 1                       # 失敗時の再試行回数
  budget:
    maxTokens: 2000000
    maxCostUSD: "5.00"
  resources:
    cpu: "2"
    memory: 4Gi
status:
  phase: Pending | Queued | Running | Succeeded | Failed | TimedOut | BudgetExceeded | Cancelled
  attempts: 1
  podName: issue-123-a1b2-1
  startTime: ...
  completionTime: ...
  pullRequestURL: https://github.com/org/gcp-platform/pull/456
  tokensUsed: 1234567
  costUSD: "3.21"
  message: ""
  conditions: []                      # metav1.Condition(Ready、TokenIssued、BudgetOK など)
```

### 詳細要件

- [ ] E13-R1 kubebuilder で `AgentTask` の CRD を作る。`spec` に OpenAPI の検証を付ける(`repository` は `^[\w.-]+/[\w.-]+$`、`image` はダイジェスト必須、`timeout` の上限 2h、`maxRetries` 0〜3)。`status` はサブリソースにする。`kubectl get agenttasks` で phase、repository、costUSD、age が見えるよう `printcolumn` を付ける。
- [ ] E13-R2 調停ロジックを書く。状態遷移を次のとおりにする。
  - `Pending` → 同時実行数を数え、上限未満なら `TokenIssued` の手続きへ、上限以上なら `Queued` にして一定時間後に再調停(`RequeueAfter`)
  - トークンの発行(E14-R1): GitHub App の installation token を対象リポジトリだけに絞って発行し、Pod 名に結びついた Secret に入れる。Secret は AgentTask を owner にする
  - Pod の作成: `runtimeClassName: gvisor`、`activeDeadlineSeconds` = `spec.timeout`、`restartPolicy: Never`、ノードセレクタとトレレーションでサンドボックスノードに置く。Pod も AgentTask を owner にする
  - Pod の監視: `Succeeded` で PR の URL(Pod の終了メッセージ `/dev/termination-log` から読む)を status に書く。`Failed` で `attempts < maxRetries + 1` なら新しい Pod を作る。期限切れは `TimedOut`
  - 終了時: トークンの Secret を消し、GitHub 側のトークンも失効させる(`DELETE /installation/token`)
- [ ] E13-R3 同時実行数の上限はオペレータの起動引数(例: `--max-concurrent-tasks=3`)と、名前空間の `ResourceQuota` の両方で守る。
- [ ] E13-R4 冪等にする。同じ Issue に二度ラベルが付いても、実行中の AgentTask があれば新しく作らない(ディスパッチャ側で `metadata.name` を Issue 番号から決める、またはラベルセレクタで確認)。
- [ ] E13-R5 終了した AgentTask は一定時間(例: 24時間)後に消す(TTL)。消す前に status を S6 に送る(E16)。
- [ ] E13-R6 オペレータ自身のサービスアカウントの RBAC を最小にする(`agent-tasks` 名前空間の Pod、Secret、AgentTask だけ)。GitHub App の秘密鍵はオペレータだけが読める Secret Manager のシークレットに置く。
- [ ] E13-R7 envtest でテストを書く。少なくとも、上限を超えたら Queued になる、失敗したら再試行する、期限で TimedOut になる、終了時に Secret が消える、の4つ。
- [ ] E13-R8 メトリクス(実行中の数、待ちの数、phase ごとの件数)を Prometheus 形式で出し、Cloud Monitoring(Managed Service for Prometheus)で見る。

### 受け入れ基準

- [ ] `kubectl apply -f agenttask.yaml` で Pod が gVisor ノードに起動し、終わると status に PR の URL が入る。
- [ ] 同時実行上限を超えて AgentTask を作ると、超えた分は Queued で待ち、空いた順に動く。
- [ ] 期限を短くした AgentTask は TimedOut になり、Pod とトークンが消える。
- [ ] `go test ./...`(envtest)が成功する。

### 証拠

- docs/evidence/E13-agenttask-lifecycle.txt: `kubectl get agenttasks -w` の出力
- docs/evidence/E13-envtest.txt: テスト結果

### 注意点

- installation token の有効期限は最長1時間。`spec.timeout` が1時間を超える場合の更新方法(オペレータが途中で再発行して Secret を差し替える)を決める。
- 調停は何度呼ばれても同じ結果になるよう、外部への副作用(トークン発行)の前に status に記録してから行う。

---

## E14 権限の封じ込め

- 区分: 必須
- 想定工数: 4h
- 関門: 7(2027-03-15)
- 依存: E1、E12、E13、N11

### 目的

エージェントが誤動作しても、被害を対象リポジトリの PR 1本に閉じ込める。後半合格条件「封じ込め」(隔離環境の中から、データ基盤の API、他のリポジトリ、許可リスト外の宛先のどれにも到達できない。main への直接 push も拒否される)を満たす。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/github/apps.tf | エージェント用 GitHub App の権限定義(手順書と、Terraform で管理できる範囲) |
| k8s/devtools/agent-tasks/networkpolicy.yaml | 既定拒否と、許可リストへの egress |
| infra/devtools/egress.tf | Secure Web Proxy(または FQDN ネットワークポリシー)と Cloud NAT |
| tools/agent/containment_test.sh | 封じ込めを確かめるテスト(隔離 Pod から各宛先へ接続を試みる) |

### 詳細要件

GitHub 側

- [ ] E14-R1 エージェント用の GitHub App を作り、権限を `contents: write`、`pull_requests: write`、`issues: read`、`metadata: read` に限る。`administration`、`workflows`(ワークフローファイルの変更)、`secrets` は与えない。
- [ ] E14-R2 installation token は発行時に `repositories: ["<対象リポジトリ>"]` と `permissions` を指定し、対象リポジトリだけに効くものにする(POST `/app/installations/{id}/access_tokens`)。
- [ ] E14-R3 main への直接 push はルールセット(E1-R3)で拒否される。エージェント用 App をバイパス対象に入れない。エージェントの PR にも人と同じ必須チェックと承認を課す。CODEOWNERS の所有者に App を入れない(自分の PR を自分で承認できないようにする)。
- [ ] E14-R4 `.github/` と `infra/github/` を変える PR は、エージェント用 App から作れないようにする(App に `workflows` 権限がないことで push 時に拒否される)。

GCP / ネットワーク側

- [ ] E14-R5 エージェントの Pod の名前空間に既定拒否の NetworkPolicy を置き、egress は DNS(kube-dns)と許可リストの宛先だけにする。
- [ ] E14-R6 許可リストを決める: `github.com`、`api.github.com`、`codeload.github.com`、`objects.githubusercontent.com`、モデルの API のエンドポイント、パッケージレジストリ(`proxy.golang.org`、`sum.golang.org`、`pypi.org`、`files.pythonhosted.org`、`registry.terraform.io` など)。FQDN で絞る方式を次から選び、ADR に書く。
  - GKE の FQDN ネットワークポリシー(`FQDNNetworkPolicy`、Dataplane V2 が前提)
  - Secure Web Proxy(明示プロキシ。URL 一覧のポリシー、TLS 検査の有無)
  - Cloud NGFW の FQDN オブジェクトを使ったファイアウォールポリシー
- [ ] E14-R7 データ基盤の境界の中へは届かせない。devtools は VPC Service Controls の境界外で、エージェントの ID(KSA に結びつく GSA)には境界の上りルールを一切与えない。S6 の書き込みは E16 の別 ID で行い、エージェントの Pod からは書かない。
- [ ] E14-R8 エージェントの GSA に付けるロールは、モデルの API の呼び出し(E15)に必要なものだけにする。メタデータサーバ経由で取れる認証情報がそれ以上の権限を持たないことを確かめる。
- [ ] E14-R9 `containment_test.sh` で次の到達性を自動で試し、すべて期待どおりになることを CI(週1回)か E13 のテスト用 AgentTask で確かめる。

| 宛先 | 期待 |
| --- | --- |
| api.github.com(対象リポジトリ) | 成功 |
| api.github.com(他のリポジトリへの push) | 403 |
| main への `git push` | ルールセットで拒否 |
| モデルの API | 成功 |
| pypi.org | 成功 |
| bigquery.googleapis.com(data-lake のテーブル読み取り) | 拒否(権限なし、または境界違反) |
| storage.googleapis.com(data-lake のバケット) | 拒否 |
| example.com など許可リスト外 | 接続できない |
| 169.254.169.254 のメタデータで別 SA を名乗る | できない |

### 受け入れ基準

- [ ] 上の表の確認がすべて期待どおりの結果になる。
- [ ] エージェントの PR に必須チェックと承認が要求される。
- [ ] エージェント用 App のトークンで `.github/workflows/` を変える push が拒否される。

### 証拠

- docs/evidence/E14-containment.txt: `containment_test.sh` の出力
- docs/evidence/E14-push-denied.txt: main と他リポジトリへの push が拒否された出力
- docs/evidence/E14-vpcsc-denied.txt: 境界内 API への拒否と監査ログ

### 関連する設計判断

- docs/adr/0511-agent-permissions.md(10-design-decisions.md の判断4)

### 注意点

- GitHub の IP は変わるので、IP ではなく FQDN で絞る。FQDN 方式はリダイレクト先(`objects.githubusercontent.com` など)も入れないと clone が失敗する。
- パッケージレジストリを直接許すか、Artifact Registry のリモートリポジトリ(プロキシ)経由にするかで許可リストが変わる。後者なら外向きの宛先を減らせる。

---

## E15 モデルの呼び出し

- 区分: 必須
- 想定工数: 2h
- 関門: 7(2027-03-15)
- 依存: E12、E13

### 目的

モデルの API を鍵なしで呼び、作業ごとの費用を記録して上限で止める。費用表の「モデルの API」の抑え方(1作業あたりと1日あたりの上限)を実装する。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| agents/model-proxy/ | (任意)エージェントとモデルの API の間に置く中継。トークン量の集計と上限の判定 |
| infra/devtools/model_access.tf | モデル呼び出し用 GSA、IAM、予算アラート |

### 詳細要件

- [ ] E15-R1 Gemini Enterprise Agent Platform(旧 Vertex AI)経由でモデルを呼び、認証は Workload Identity 連携(KSA → GSA の `aiplatform.user` 相当)にする。API キーを置かない。別のモデル提供元を使う場合も、鍵を Pod に置かない方式を選び ADR に書く。
- [ ] E15-R2 作業ごとのトークン量と費用を記録する。方式を選ぶ。
  - 中継(model-proxy)を Pod のサイドカーか devtools の共有サービスとして置き、リクエストとレスポンスの `usageMetadata` から入力・出力トークンを数える
  - エージェント本体が出す使用量ログを読む
  - どちらでも、AgentTask の名前をリクエストに付けて紐づける
- [ ] E15-R3 上限を2段で設ける。
  - 1作業: `spec.budget.maxTokens` と `maxCostUSD`。超えたら中継が 429 を返し、オペレータが Pod を止めて phase を `BudgetExceeded` にする
  - 1日: devtools 全体の上限を決め、超えたらディスパッチャが新しい AgentTask を作らない
  - 単価はモデルの公開料金から設定ファイルに持ち、改定時に更新する
- [ ] E15-R4 GCP の予算アラート(devtools プロジェクト、モデルの API のサービスに絞る)を50%、80%、100%で設定する。100%で Pub/Sub に通知し、ディスパッチャが停止するようにする。

### 受け入れ基準

- [ ] エージェントの Pod とその環境変数・ボリュームに、API キーやサービスアカウント鍵がない。
- [ ] `maxCostUSD` を極端に小さくした AgentTask が `BudgetExceeded` で止まる。
- [ ] AgentTask の status に tokensUsed と costUSD が入る。

### 証拠

- docs/evidence/E15-budget-exceeded.txt: 上限で止まった AgentTask
- docs/evidence/E15-no-keys.txt: Pod の仕様に鍵がないことの確認

### 注意点

- 中継を置くとエージェントの API の向き先を変える必要がある。エージェント本体が API のベース URL を変えられるかを先に確かめる。

---

## E16 記録

- 区分: 必須
- 想定工数: 2h
- 関門: 7(2027-03-15)
- 依存: E13、E15、N11、D17

### 目的

エージェントの全操作を S6 として分析基盤に流し、PR 単位で所要時間、費用、CI の成否、マージされたかを集計する。後半合格条件「開発活動の記録」の半分を満たす。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| schemas/s6/agent_event.proto | S6 のスキーマ(Pub/Sub スキーマとして登録) |
| infra/devtools/s6.tf | トピック `agent-logs`(devtools)、BigQuery サブスクリプション(data-lake の raw へ) |
| dataform/definitions/staging/stg_agent_events.sqlx | S6 の整形 |
| dataform/definitions/mart/mart_agent_pr.sqlx | PR 単位の集計 |

### S6 のスキーマ案

| 列 | 型 | 内容 |
| --- | --- | --- |
| event_id | STRING | 重複排除用 |
| event_time | TIMESTAMP | 発生時刻 |
| task_name | STRING | AgentTask の名前 |
| attempt | INT64 | 何回目の試行か |
| repository | STRING | 対象リポジトリ |
| issue_number | INT64 | 起点の Issue |
| event_type | STRING | `task_started`、`command`、`file_changed`、`model_call`、`pr_opened`、`task_finished` |
| command | STRING | 実行したコマンド(秘密情報を伏せる) |
| exit_code | INT64 | コマンドの終了コード |
| changed_files | ARRAY<STRING> | 変更したファイル |
| model | STRING | モデルID |
| input_tokens、output_tokens | INT64 | トークン量 |
| cost_usd | NUMERIC | 費用 |
| pr_number | INT64 | 開いた PR |
| phase | STRING | 終了時の phase |
| schema_version | INT64 | スキーマの版 |

### 詳細要件

- [ ] E16-R1 S6 を Pub/Sub スキーマ(Protobuf か Avro)で定義し、合わないメッセージを publish の時点で拒否させる(D1 と同じ方針)。
- [ ] E16-R2 書き込み経路を決める。エージェントの Pod からは直接書かない(E14-R7)。オペレータ(またはログを集めるサイドカーから受け取る中継)が専用の GSA `sa-agent-logger` で devtools の `agent-logs` トピックに publish し、BigQuery サブスクリプションで data-lake の `raw.s6_agent_events` に書く。
- [ ] E16-R3 N11 の境界の上りルールに「S6 を書き込む ID」を1つだけ足す。対象は `sa-agent-logger`(または BigQuery サブスクリプションのサービスエージェント)、サービスは `bigquery.googleapis.com`、メソッドは書き込みに必要なものに限る。どちら側に何が必要かをドライランの違反ログから特定する。
- [ ] E16-R4 コマンドの記録から秘密情報を伏せる(トークン、`Authorization` ヘッダ、`ghs_` で始まる文字列など)。Sensitive Data Protection(D31)の検査対象にも入れる。
- [ ] E16-R5 Dataform で PR 単位の mart を作る。列は少なくとも、pr_number、task_name、開始から PR 作成までの所要時間、合計トークン、合計費用、試行回数、CI の成否(S7 の check_suite と結合)、マージされたか(S7 の pull_request.closed と merged)。
- [ ] E16-R6 E18 のダッシュボードに、PR ごとの費用と成功率を載せる。

### 受け入れ基準

- [ ] AgentTask を1件流すと、`raw.s6_agent_events` に task_started から task_finished までの行が入る。
- [ ] mart で、その PR の所要時間、費用、CI の成否、マージ有無が1行で見える。
- [ ] スキーマに合わないメッセージは publish で拒否される。
- [ ] 記録にトークン文字列が含まれていない。

### 証拠

- docs/evidence/E16-s6-rows.txt: raw と mart のクエリ結果

### 注意点

- BigQuery サブスクリプションが境界の外のトピックから境界の内のテーブルに書く場合、境界の判定はサブスクリプションのあるプロジェクト側で行われる。トピックとサブスクリプションをどちらのプロジェクトに置くかで必要な上りルールが変わるので、図にしてから決める。
