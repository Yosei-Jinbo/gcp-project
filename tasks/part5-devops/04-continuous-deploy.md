# 第5部 開発基盤の自動化 / 配送の土台(継続的デプロイ)

> 出典: gcp-project-all.md 第5部「配送の土台」E5

## このセクションのゴール

main にマージされた変更が、種類に応じた経路で本番に届く。GKE のマニフェストは GitOps で同期され、配信 API は Cloud Deploy のカナリアで段階的に出され、Dataflow は Flex テンプレートから D13 の入れ替え手順で無停止に切り替わり、Terraform の apply は承認を経て動く。人は承認ボタンを押す以外に本番を操作しない。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| E5 | 継続的デプロイ | 必須 | 8h | 6(2027-02-15) | E1、E2、E4、P7、P8、D13 |

## 前提

- E4 で署名済みイメージがダイジェスト付きで Artifact Registry にある。
- D13 の「互換性のある更新」と「ドレインしてからの再起動」を手で1回ずつ通した手順書がある。
- 配信 API が Gateway API で内部 ALB に載っている(P8)。

---

## E5 継続的デプロイ

- 区分: 必須
- 想定工数: 8h
- 関門: 6(2027-02-15)
- 依存: E1、E2、E4、P7、P8、D13

### 目的

後半合格条件「変更の一周」の後半(GitOps を通って本番に届く。コンソール操作も手元からの apply も使わない)を満たす。M12 の継続学習で開くモデル昇格の PR も、この経路でカナリア → 昇格に進む。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| k8s/base/、k8s/overlays/prod/ | 本番の Kustomize(GitOps の同期元) |
| k8s/gitops/ | Config Sync の `RootSync`/`RepoSync`、または Argo CD の `Application`/`AppProject` |
| infra/platform/config_sync.tf か infra/platform/argocd.tf | GitOps ツールの導入(GKE Fleet の機能か Helm) |
| deploy/serving-api/clouddeploy.yaml | Cloud Deploy の `DeliveryPipeline` と `Target` |
| deploy/serving-api/skaffold.yaml | Cloud Deploy が使う Skaffold 設定 |
| infra/platform/clouddeploy.tf | `google_clouddeploy_delivery_pipeline`、`google_clouddeploy_target` |
| pipelines/beam/flex/ | Flex テンプレートの Dockerfile、メタデータ(metadata.json) |
| .github/workflows/deploy-dataflow.yml | テンプレートのビルドと D13 の入れ替え |
| .github/workflows/terraform-apply.yml | 承認つき apply |
| tools/dataflow/update_or_drain.py | 互換性の判定と、更新かドレインかの切り替え |
| docs/adr/0506-gitops-tool.md、docs/adr/0507-pull-vs-push-deploy.md | ツール選定と、プル型/押し込み型の使い分け |

### 詳細要件

GitOps(GKE のマニフェスト)

- [ ] E5-R1 Config Sync と Argo CD のどちらかを選ぶ。観点は、Terraform からの導入のしやすさ(Config Sync は GKE Fleet の `google_gke_hub_feature` で入る)、同期状態の見やすさ(Argo CD は UI がある)、境界内での運用(UI を出すなら N17 との関係)、ドリフト自動修復、マルチクラスタ(platform と devtools)。選定理由を ADR 0506 に書く。
- [ ] E5-R2 同期元は単一リポジトリの `k8s/overlays/prod/`。リポジトリへの認証は GitHub App か Workload Identity(Config Sync の `gcpserviceaccount` で Secure Source Manager などを使う場合)にし、デプロイキーや個人トークンを置かない。
- [ ] E5-R3 自動同期と自動修復(selfHeal / Config Sync の既定動作)を有効にし、クラスタで手で変えたマニフェストが元に戻ることを確かめる。
- [ ] E5-R4 イメージの更新は、E4 のビルド後に「k8s のダイジェストを書き換える PR」を自動で開く形にする(CI から直接クラスタに `kubectl apply` しない)。この PR は E7 の自動マージ規約に従う。

配信 API のカナリア(Cloud Deploy)

- [ ] E5-R5 Cloud Deploy の `DeliveryPipeline` を作る。ターゲットは `staging`(検証用名前空間)と `prod` の2つ。`prod` には `requireApproval: true` を付ける。prod の戦略は `canary` で、`canaryDeployment.percentages: [10, 50]`、`verify: true`。トラフィック分割は Gateway API の `HTTPRoute` を使う(`serviceNetworking` ではなく `gatewayServiceMesh` 系の設定)。
- [ ] E5-R6 検証(`verify`)の中身を決める。配信 API に対して、既知のテナントとフローで Bigtable と BigQuery の結果を返すかを確かめるコンテナを走らせる。失敗したら自動でロールバックする。
- [ ] E5-R7 リリースの作成は main へのマージをきっかけに CI が `gcloud deploy releases create` を呼ぶ。配信 API だけは GitOps ではなく Cloud Deploy の管理下に置くので、GitOps の同期対象から配信 API の Deployment を外し、二重管理を避ける。

Dataflow(Flex テンプレートと D13 の自動化)

- [ ] E5-R8 Beam パイプラインを Flex テンプレートとしてビルドする(`gcloud dataflow flex-template build`)。テンプレートのイメージは E4 の経路で署名し、テンプレートファイルは data-proc のバケットにコミット SHA ごとに置く。
- [ ] E5-R9 入れ替えの方式を自動で選ぶ。
  - まず `--update` と `--transformNameMapping` で互換性のある更新を試す(Dataflow は互換性チェックに失敗すると更新を拒否する)
  - 拒否されたら、ドレイン(`gcloud dataflow jobs drain`)→ 完了待ち → 新しいジョブを同じサブスクリプションから起動、に切り替える
  - どちらでも、切り替え前後で生成器の正解と集計を比べるステップを入れる
- [ ] E5-R10 Dataflow のデプロイは承認つき(GitHub Environments の `prod-dataflow`)にする。ドレインを選んだ場合は、その旨を PR とリリースのコメントに残す。

Terraform の承認つき apply

- [ ] E5-R11 apply を GitHub Environments(`prod-infra`)の保護ルールに載せる。必須レビュー担当者を1人以上、待機時間を0、デプロイ可能なブランチを main に限定する。
- [ ] E5-R12 apply は PR の時点で保存した plan をそのまま適用するのではなく、main 上で plan を作り直して承認画面に要約を出し、承認後に適用する。plan と apply の間に main が進んだら作り直す。
- [ ] E5-R13 apply 用のサービスアカウントと Workload Identity の属性条件は、`environment:prod-infra` のクレーム(`assertion.environment`)を含めて絞る。PR のジョブからは apply 用の ID を名乗れないようにする。

### 受け入れ基準

- [ ] k8s/ のマニフェストを変えた PR をマージすると、手で `kubectl` を打たずにクラスタに反映される(`nomos status` か `argocd app get` で Synced)。
- [ ] クラスタで手動変更したリソースが自動で元に戻る。
- [ ] 配信 API の新しい版が 10% → 50% → 100% の順で出る。検証失敗を仕込んだ版は自動でロールバックされる。
- [ ] Beam の互換性のある変更は更新で、互換性のない変更はドレイン → 再起動で入れ替わり、どちらも集計が正解と一致する。
- [ ] Terraform の変更は承認するまで apply されず、承認後に apply される。PR のジョブから apply 用の ID で認証しようとすると拒否される。

### 証拠

- docs/evidence/E5-gitops-synced.txt: 同期状態の出力
- docs/evidence/E5-canary.png: Cloud Deploy のロールアウト画面
- docs/evidence/E5-dataflow-swap.txt: 更新とドレインの2通りのログと正解比較
- docs/evidence/E5-approval.png: GitHub Environments の承認画面

### 関連する設計判断

- docs/adr/0506-gitops-tool.md
- docs/adr/0507-pull-vs-push-deploy.md(10-design-decisions.md の判断1)

### 注意点

- Cloud Deploy のカナリアで Gateway API を使う場合、`HTTPRoute` と `Service` の名前を Cloud Deploy の約束に合わせる必要がある。先に公式の設定例を確認する。
- Dataflow の互換性チェックは、ステップ名の変更や結合の追加で失敗しやすい。`transformNameMapping` を CI の成果物として生成するか、手で管理するかを決める。
- Config Sync と Argo CD はどちらも自動修復を持つ。Cloud Deploy が管理するリソースまで同期対象に入れると、カナリア中に元に戻されるので対象を分ける。
