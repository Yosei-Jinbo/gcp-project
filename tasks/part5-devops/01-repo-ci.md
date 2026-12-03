# 第5部 開発基盤の自動化 / 配送の土台(リポジトリと CI)

> 出典: gcp-project-all.md 第5部「配送の土台」E1、E2

## このセクションのゴール

全コードを単一リポジトリに集め、main を人も機械も直接書き換えられない状態にする。プルリクエストを開くと、変更されたパスに応じた検査だけが走り、その結果がマージの必須条件になる。以後の E3〜E18 はすべて、この「PR → 必須チェック → マージキュー → main」の流れに乗る。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| E1 | リポジトリと保護 | 必須 | 2h | 6(2027-02-15) | P3 |
| E2 | CI | 必須 | 5h | 6(2027-02-15) | E1、P3、D7、D19 |

## 前提

- GitHub の組織が作成済みで、非公開リポジトリでもルールセットとマージキューを使えるプランであることを確認済み(00-common/01-prerequisites.md)。
- P3 の Workload Identity 連携(GitHub Actions → GCP)が動いており、PR で plan、main で apply が走っている。
- 前半で作った infra/、generator/、pipelines/、dataform/、dags/、k8s/ がすでにリポジトリにある。

---

## E1 リポジトリと保護

- 区分: 必須
- 想定工数: 2h
- 関門: 6(2027-02-15)
- 依存: P3

### 目的

後半の目標7「すべての変更をプルリクエスト経由で本番まで届ける」の入口を作る。E7〜E12 の自動 PR やエージェントの PR も、人の PR と同じ保護に従わせるため、保護の設定自体をコードで管理する。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/github/ | GitHub 側の設定を管理する Terraform(独立した状態。seed のバケットに `github/` の接頭辞で置く) |
| infra/github/repository.tf | リポジトリ本体、既定ブランチ、マージ方式 |
| infra/github/ruleset.tf | main のルールセット(`github_repository_ruleset`) |
| infra/github/teams.tf | CODEOWNERS が参照するチーム(`github_team`、`github_team_repository`) |
| .github/CODEOWNERS | ディレクトリごとの所有者 |
| .github/pull_request_template.md | PR の記入欄(変更理由、影響範囲、検証方法、関連 ADR) |
| docs/adr/0501-repository-protection.md | ルールセットを Terraform 管理にする判断 |

GitHub 上に作るもの: リポジトリ、ルールセット1つ(対象 `refs/heads/main`)、チーム2つ以上(例: `platform-owners`、`data-owners`)、マージキュー。

### 詳細要件

- [ ] E1-R1 全コードを1つのリポジトリにまとめる。トップレベルのディレクトリは課題書「提出物」の表(infra/、generator/、pipelines/、dataform/、dags/、k8s/、agents/、ml/、tools/、.github/、docs/)に合わせる。
- [ ] E1-R2 GitHub の設定は `integrations/github` プロバイダで Terraform 管理にする。旧来のブランチ保護(`github_branch_protection`)ではなくルールセット(`github_repository_ruleset`)を使い、選んだ理由を ADR 0501 に書く。プロバイダの認証は個人トークンではなく GitHub App(管理用 App を1つ作る)の installation token を使う。
- [ ] E1-R3 main のルールセットに次を入れる。
  - 削除禁止、強制 push 禁止(`deletion`、`non_fast_forward`)
  - PR 必須(`pull_request`): 承認1件以上、CODEOWNERS のレビュー必須、新しい push で承認を取り消す、最後の push をした人以外の承認を要求、未解決の会話があればマージ不可
  - 必須チェック(`required_status_checks`): E2 の集約ジョブ `ci-gate` を1つだけ必須にする(パスごとのジョブを個別に必須にすると、スキップされたジョブで PR が止まるため)。E4 の `image-scan`、E6 の `policy-check` は後で追加する
  - 線形履歴(`required_linear_history`)、マージ方式は squash のみ
  - マージキュー(`merge_queue`): マージ方式 squash、グループの最大サイズ5、待ち時間の上限を決める(決め方: CI の所要時間 × 2 程度)
- [ ] E1-R4 バイパスを許すアクターを決める。原則は誰も許さない。組織管理者の緊急用バイパスを残す場合は `bypass_mode = "pull_request"` に限り、使った記録を S7 で追えるようにする。
- [ ] E1-R5 CODEOWNERS を書く。少なくとも次の単位で所有者を分ける: `/infra/`、`/infra/github/`(保護設定そのもの。最も厳しく)、`/pipelines/`、`/dataform/`、`/k8s/`、`/agents/`、`/ml/`、`/.github/`。個人で進める場合でも、チームを所有者にしておき、エージェント用 App が所有者に入らないようにする。
- [ ] E1-R6 マージキューから CI が動くよう、E2 のワークフローに `merge_group` イベントを入れる(E2-R1 と連動)。
- [ ] E1-R7 リポジトリ設定で、マージ後のブランチ自動削除、Actions の `GITHUB_TOKEN` の既定権限を `contents: read` に下げる、フォークからの PR でシークレットを渡さない、を設定する。
- [ ] E1-R8 第5部の配送経路が動いた日(関門6の前)を docs/runbook.md に記録し、その日以降は手元からの push と apply を行わない。

### 受け入れ基準

- [ ] `gh api repos/{owner}/{repo}/rulesets` の出力に main 対象のルールセットがあり、上記のルールが含まれる。
- [ ] `git push origin main` を直接実行すると拒否される(`GH013: Repository rule violations found` などが出る)。
- [ ] `git push --force` と main の削除が拒否される。
- [ ] CODEOWNERS の対象ファイルを変えた PR に、所有チームのレビュー要求が自動で付く。
- [ ] 必須チェックが未完了の PR は「Merge when ready」でキューに入り、キュー上の CI が通ってからマージされる。
- [ ] `terraform plan`(infra/github)が差分なしで終わる。

### 証拠

- docs/evidence/E1-ruleset.txt: `gh api` によるルールセットの出力
- docs/evidence/E1-direct-push-denied.txt: 直接 push が拒否されたときの出力
- docs/evidence/E1-merge-queue.png: マージキューで処理された PR の画面

### 関連する設計判断

- docs/adr/0501-repository-protection.md

### 注意点

- 非公開リポジトリでルールセットとマージキューを使うには、組織のプランが条件を満たす必要がある。満たさない場合は公開リポジトリにするか、プランを上げる判断を ADR に残す。
- 必須チェックの名前はジョブ名(`name:`)と完全一致で照合される。ワークフローを改名すると PR が永久に待ち状態になるので、`ci-gate` の名前は固定する。
- ルールセットを Terraform で入れる前に CI がすべて緑であることを確かめる。先に保護を入れると、CI 修正の PR 自体がマージできなくなる。

---

## E2 CI

- 区分: 必須
- 想定工数: 5h
- 関門: 6(2027-02-15)
- 依存: E1、P3、D7、D19、生成器(00-common/02-generator.md)

### 目的

変更に必要な検査だけを短時間で走らせ、結果を1つの必須チェックに集約する。E3(検証環境)、E4(供給網)、E6(ポリシー検査)、M13(ML の CI)はこのワークフローにジョブを足す形で載せる。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| .github/workflows/ci.yml | PR と `merge_group` で動く本体。変更検出 → 検査ジョブ → `ci-gate` |
| .github/workflows/terraform-apply.yml | main へのマージで動く apply(P3 で作ったものを E5-R8 の承認つきに改める) |
| .github/actions/setup-gcp/action.yml | Workload Identity 連携の認証をまとめた composite action |
| .github/filters.yml | パスフィルタの定義 |
| .tflint.hcl | tflint の設定(google ルールセット) |
| .golangci.yml | golangci-lint の設定 |
| pipelines/beam/tests/ | Beam の単体テスト(TestStream で遅延と重複を再現) |
| docs/adr/0502-ci-path-filtering.md | パスで検査を絞る方式の判断 |

### 詳細要件

- [ ] E2-R1 トリガーは `pull_request`(opened、synchronize、reopened)と `merge_group`。`concurrency` を PR 番号単位で設定し、新しい push で古い実行を取り消す。
- [ ] E2-R2 最初のジョブ `changes` で変更パスを判定する(`dorny/paths-filter` を使う。`merge_group` では比較元を `github.event.merge_group.base_sha` にする)。フィルタは少なくとも次の5つ。
  - `terraform`: `infra/**`
  - `beam`: `pipelines/beam/**`、スキーマ定義
  - `dataform`: `dataform/**`
  - `go`: `generator/**`、`agents/**`、`tools/**` のうち `*.go`、`go.mod`、`go.sum`
  - `workflows`: `.github/**`(変更時は全検査を走らせる)
- [ ] E2-R3 Terraform の検査ジョブ。層(bootstrap、network、platform、data、github)ごとに matrix で並列にし、変更のあった層だけ動かす。
  - `terraform fmt -check -recursive`
  - `terraform init -backend=false` → `terraform validate`
  - `tflint --recursive`(google プラグインを有効化)
  - `terraform plan -lock=false -out=tfplan` → `terraform show -json tfplan > plan.json`(E6 のポリシー検査に渡す成果物として保存)
  - plan の要約を PR にコメントする(同じコメントを上書き更新する)
  - plan 用のサービスアカウントは読み取り系のロールだけにし、apply 用と分ける
- [ ] E2-R4 Beam の検査ジョブ。言語に合わせて `pytest` か `mvn test` を動かす。テスト用ストリーム(Python は `TestStream`、Java は `TestStream`)で、次の3つを最低限再現する。
  - 同じイベントIDの重複が D9 で1件になる
  - ウォーターマークより遅れたが許容遅延内のレコードが集計を訂正する(D8 の遅延トリガー)
  - 許容遅延を超えたレコードが捨てられ、件数がメトリクスに出る
  - 期待値は生成器の固定シードの正解データから作る
- [ ] E2-R5 Dataform の検査ジョブ。`dataform compile` が通ること、`dataform run --dry-run`(または API のコンパイル結果に対するドライランクエリ)で BigQuery の構文と参照先が通ることを確かめる。ドライランは開発用リリース構成と同じデータセット名で行う。
- [ ] E2-R6 Go の検査ジョブ。モジュールごとに `golangci-lint run`、`go test -race -cover ./...`、`go vet`。カバレッジを成果物として保存する(全体で80%以上を目標にする)。
- [ ] E2-R7 集約ジョブ `ci-gate` を作る。`needs` に全検査ジョブを並べ、`if: always()` で動かし、どれかが `failure` か `cancelled` なら失敗、`skipped` は成功扱いにする。E1-R3 の必須チェックはこのジョブだけにする。
- [ ] E2-R8 GCP への認証は `.github/actions/setup-gcp` に集め、`google-github-actions/auth` の Workload Identity 連携だけを使う。`permissions` はジョブごとに `id-token: write`、`contents: read`、PR コメントが必要なジョブだけ `pull-requests: write` にする。
- [ ] E2-R9 依存のキャッシュ(Go modules、pip、Terraform プロバイダ)を入れ、1回の CI を目安10分以内に収める。超える場合は遅いジョブを特定して記録する。
- [ ] E2-R10 サードパーティの Action はコミット SHA で固定する(E7 の Renovate が更新する)。

### 受け入れ基準

- [ ] `dataform/` だけを変えた PR では Dataform のジョブだけが走り、他は skipped、`ci-gate` は成功になる。
- [ ] Terraform の書式を崩した PR で `ci-gate` が失敗し、マージできない。
- [ ] D9 の重複排除をわざと外した PR で Beam のテストが失敗する。
- [ ] plan の要約が PR にコメントされ、plan.json が成果物として残る。
- [ ] マージキュー上でも同じワークフローが動き、成功した場合だけ main に入る。
- [ ] ワークフローのどこにもサービスアカウント鍵やシークレット化された JSON 鍵がない(`grep -r "credentials_json" .github/` が0件)。

### 証拠

- docs/evidence/E2-path-filter.png: 変更パスに応じてジョブがスキップされた実行画面
- docs/evidence/E2-failing-check.png: 検査の失敗でマージが止まった PR
- docs/evidence/E2-beam-teststream.txt: 遅延と重複のテストの出力

### 関連する設計判断

- docs/adr/0502-ci-path-filtering.md

### 注意点

- `paths:` をワークフローのトリガー側に書くと、ワークフロー自体が起動せず必須チェックが「待機中」のまま残る。トリガーは絞らず、ジョブ内で判定する。
- `merge_group` イベントでは `pull_request` 系のコンテキスト(`github.event.pull_request`)が空になる。PR コメントのステップは `pull_request` のときだけ動かす。
- plan をマージキュー上で実行すると、P3 の属性条件(リポジトリとブランチ)に `gh-readonly-queue/main/*` のブランチ名が入る。Workload Identity プールの属性条件を見直す。
