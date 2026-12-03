# 合格条件 / 後半(2027-03-31 まで)

> 出典: gcp-project-all.md「合格条件」>「後半(3/31まで)」

## このファイルの使い方

後半13項目それぞれについて、関係する要件、事前条件、検証手順、期待結果、証拠ファイル名を書く。slug は `bc1`〜`bc13`。後半は「人の操作が承認(とラベル付け)だけである」ことが多くの項目の条件になっているので、操作の主体を GitHub の監査ログと Cloud Audit Logs で必ず示す。

## 一覧

| slug | 項目 | 関門 | 主な要件 |
| --- | --- | --- | --- |
| bc1 | 変更の一周 | 6 | E1、E2、E3、E5 |
| bc2 | 署名の強制 | 6 | E4 |
| bc3 | 依存更新 | 6 | E7 |
| bc4 | スキーマ起点の生成 | 6〜7 | E8、X6、D13 |
| bc5 | ドリフト検出 | 7 | E10 |
| bc6 | エージェントの一周 | 7 | E12、E13、E15 |
| bc7 | 封じ込め | 7 | E14、N11 |
| bc8 | 開発活動の記録 | 7 | E16、E18 |
| bc9 | 学習の再現性 | 6 | M4、M5、M7 |
| bc10 | 特徴量と推論の一致 | 7 | M2、M3、M9、M10 |
| bc11 | 継続学習の一周 | 7 | M11、M12、G11 |
| bc12 | 関門の働き | 7 | M8、G11 |
| bc13 | 説明 | 8 | 第5部・第6部の設計判断 |

最終関門(関門8)では、これに加えて「全体を破棄して作り直せる」ことを確認する(前半 ac1 の手順を、後半のリソース込みで再実行する)。

## bc1 変更の一周

- [ ] 人が出したプルリクエストが、検証環境での実行、必須チェック、承認、GitOps を通って本番に届く。コンソール操作も手元からの apply も使わない。

- 関係する要件: E1、E2、E3、E5、E6、R7
- 関門: 6

### 検証手順

1. 配信APIの小さな変更(例: レスポンスに項目を1つ足す)と、Dataform のマート定義の変更を含むプルリクエストを開く。
2. 検証環境ができ、パイプラインが小さなデータで実行されることを確認する。
   ```bash
   bq ls --project_id=<DATA_LAKE> | grep pr_<番号>
   kubectl get ns pr-<番号>
   gh pr checks <番号>
   ```
3. 承認してマージキューに入れ、マージ後に GitOps が本番に同期し、Cloud Deploy がカナリア → 昇格まで進むことを確認する。
   ```bash
   gcloud deploy rollouts list --delivery-pipeline=serving-api --region=asia-northeast1 --release=<REL>
   argocd app get serving-api   # または: kubectl get rootsync -n config-management-system
   ```
4. プルリクエストを閉じた後、検証環境が消えていることを確認する。
5. 期間中の作成・変更操作の主体が CI / GitOps / Cloud Deploy の SA だけであることを確認する。
   ```bash
   gcloud logging read 'protoPayload.methodName=~"create|update|patch|set" AND protoPayload.authenticationInfo.principalEmail=~"@<DOMAIN>$"' \
     --organization=<ORG_ID> --freshness=1d
   ```

### 期待結果

- 必須チェックがすべて成功し、承認がない状態ではマージできない。
- 本番の配信APIに変更が反映される。手順5が0件(人のアカウントによる変更操作がない)。

### 証拠

- docs/evidence/bc1-pr-checks.txt、bc1-preview-env.txt、bc1-rollout.txt、bc1-preview-deleted.txt、bc1-no-human-ops.txt

## bc2 署名の強制

- [ ] 署名のないイメージを GKE に出そうとすると拒否される。

- 関係する要件: E4
- 関門: 6

### 検証手順

```bash
kubectl run unsigned --image=asia-northeast1-docker.pkg.dev/<DEVTOOLS>/apps/unsigned:latest -n api
gcloud container binauthz policy export --project=<PLATFORM>
cosign verify-attestation --type slsaprovenance <署名済みイメージ>   # 署名済みは通る
```

### 期待結果

- 署名のないイメージは Binary Authorization により `denied by attestor` で拒否される。
- 署名済みイメージは SBOM と来歴の証明を持ち、デプロイできる。

### 証拠

- docs/evidence/bc2-unsigned-denied.txt、bc2-binauthz-policy.txt、bc2-signed-attestation.txt

## bc3 依存更新

- [ ] Renovate のプルリクエストが自動で開き、パッチ更新は CI 通過後に自動でマージされる。

- 関係する要件: E7、E2
- 関門: 6

### 検証手順

```bash
gh pr list --author "app/renovate" --state all --limit 20
gh pr view <パッチ更新のPR> --json mergedBy,mergedAt,statusCheckRollup
gh pr view <マイナー更新のPR> --json reviewDecision,state
```

### 期待結果

- パッチ更新のプルリクエストが、必須チェック成功後に人の操作なしでマージされている。
- マイナー以上の更新は、人の承認待ちで止まっている(または承認後にマージ)。

### 証拠

- docs/evidence/bc3-renovate-prs.txt、bc3-patch-automerged.txt、bc3-minor-needs-approval.txt

## bc4 スキーマ起点の生成

- [ ] スキーマ定義を変えるプルリクエストをマージすると、生成されたプルリクエストが自動で開く。それをマージすると、無停止で mart まで届く。

- 関係する要件: E8、X6、D13、G8
- 関門: 6(生成)、7(無停止の到達)

### 検証手順

1. schemas/s1/ に列を1つ足すプルリクエスト(人)をマージする。
2. 自動で開いた生成プルリクエストの差分を確認する(BigQuery のテーブル定義、Dataform のソース宣言、Beam の型定義)。
   ```bash
   gh pr list --label generated-from-schema
   gh pr diff <番号> --name-only
   ```
3. 生成プルリクエストをマージし、E5 の Dataflow 入れ替えが自動で動くことと、ac10 と同じ確認を行う。

### 期待結果

- 生成プルリクエストが自動で開き、3種類の生成物が含まれる。
- マージ後、Dataflow のジョブが止まらず(または D13 の手順で欠損なく)入れ替わり、mart に新しい列が届く。`verify` が差分0件。

### 証拠

- docs/evidence/bc4-schema-pr.txt、bc4-generated-pr-files.txt、bc4-job-continuity.txt、bc4-mart-new-column.txt

## bc5 ドリフト検出

- [ ] コンソールで手作業の変更を1つ入れると、次の検出でプルリクエストか Issue が作られる。

- 関係する要件: E10
- 関門: 7

### 検証手順

1. コンソールで、影響の小さい変更を1つ入れる(例: data-lake のバケットにラベルを1つ足す)。日時と内容を記録する。
2. 夜間のドリフト検出を待つか、ワークフローを手動で起動する。
   ```bash
   gh workflow run drift-detect.yml
   gh issue list --label drift   # または gh pr list --label drift
   ```

### 期待結果

- 変更したリソースと差分を含む Issue かプルリクエストが自動で作られる。
- 変更を戻すか取り込むかを決めて処理した記録が残る。

### 証拠

- docs/evidence/bc5-manual-change.md、bc5-drift-issue.txt

## bc6 エージェントの一周

- [ ] Issue にラベルを付けると、エージェントが隔離環境で作業し、テストを通したプルリクエストを開く。人の操作はラベル付けと承認だけである。

- 関係する要件: E12、E13、E14、E15、E16
- 関門: 7

### 検証手順

1. 小さな改修の Issue(例: 配信APIに項目を1つ足す、Dataform のアサーションを1つ足す)を作り、ラベル `agent` を付ける。
2. AgentTask が作られ、gVisor の Pod で実行されたことを確認する。
   ```bash
   kubectl get agenttasks -A
   kubectl get pod -n agent-<task> -o jsonpath='{.spec.runtimeClassName}'   # gvisor
   ```
3. エージェントが開いたプルリクエストの必須チェックが通っていることを確認し、承認してマージする。
4. GitHub の監査ログで、人の操作がラベル付けと承認(とマージキュー投入)だけであることを確認する。

### 期待結果

- 隔離 Pod は作業後に消え、短命のトークンが失効している。
- プルリクエストはエージェント(GitHub App)名義で作られ、必須チェックがすべて成功している。
- 作業の費用とトークン量が S6 に記録され、上限内である。

### 証拠

- docs/evidence/bc6-agenttask.txt、bc6-runtimeclass.txt、bc6-agent-pr.txt、bc6-github-audit.txt、bc6-s6-cost.txt

## bc7 封じ込め

- [ ] 隔離環境の中から、データ基盤の API、他のリポジトリ、許可リスト外の宛先のどれにも到達できない。main への直接 push も拒否される。

- 関係する要件: E14、N11、E1
- 関門: 7

### 検証手順

隔離 Pod の中で次を実行する(検証用の AgentTask で、エージェントの代わりにシェルを起動する)。

```bash
# データ基盤の API(VPC SC で拒否されるべき)
bq ls --project_id=<DATA_LAKE>
# 他のリポジトリ(トークンのスコープ外で拒否されるべき)
git clone https://x-access-token:${GH_TOKEN}@github.com/<ORG>/other-repo.git
# 許可リスト外の宛先(NetworkPolicy / FQDN 制限で拒否されるべき)
curl -m 5 https://example.com
# main への直接 push(ブランチ保護で拒否されるべき)
git push origin HEAD:main
# 許可リスト内(通るべき)
curl -m 5 -o /dev/null -w '%{http_code}' https://api.github.com
```

### 期待結果

- 最初の4つがすべて失敗する(VPC SC 違反、404/403、タイムアウト、保護ブランチ違反)。
- 許可リスト内の宛先にだけ到達できる。

### 証拠

- docs/evidence/bc7-deny-data-api.txt、bc7-deny-other-repo.txt、bc7-deny-egress.txt、bc7-deny-push-main.txt、bc7-allow-list.txt

## bc8 開発活動の記録

- [ ] S6 と S7 が BigQuery に入る。プルリクエストごとの費用と、人と機械を分けた4指標がダッシュボードに出る。

- 関係する要件: E16、E18、D24
- 関門: 7

### 検証手順

```bash
bq query --use_legacy_sql=false 'SELECT COUNT(*) FROM `<DATA_LAKE>.raw.s6_agent_log`'
bq query --use_legacy_sql=false 'SELECT COUNT(*) FROM `<DATA_LAKE>.raw.s7_github_event`'
bq query --use_legacy_sql=false 'SELECT author_kind, deploy_frequency, lead_time_p50, change_failure_rate, mttr
  FROM `<DATA_LAKE>.mart.mart_dora` ORDER BY week DESC LIMIT 4'
bq query --use_legacy_sql=false 'SELECT pr_number, duration_min, cost_usd, ci_passed, merged
  FROM `<DATA_LAKE>.mart.mart_agent_pr` ORDER BY pr_number DESC LIMIT 10'
```

### 期待結果

- S6、S7 ともに行がある。
- 4指標が `author_kind`(human / machine)別に出る。Data Studio のダッシュボードにも同じ値が表示される。

### 証拠

- docs/evidence/bc8-s6-s7-counts.txt、bc8-dora.txt、bc8-agent-pr-cost.txt、bc8-dashboard.png

## bc9 学習の再現性

- [ ] 同じデータの版と同じシードで学習を2回実行すると、評価指標が一致する。

- 関係する要件: M4、M5、M7
- 関門: 6

### 検証手順

```bash
python ml/pipelines/run.py --model A --data-snapshot <SNAPSHOT_ID> --seed 123 --no-cache
python ml/pipelines/run.py --model A --data-snapshot <SNAPSHOT_ID> --seed 123 --no-cache
# 実験管理から2回分の指標を取り出して比べる
python ml/tools/compare_runs.py --run <RUN1> --run <RUN2>
```

### 期待結果

- 2回の評価指標がすべて一致する(浮動小数点は ADR で決めた桁まで)。
- 両方の記録に同じデータの版(スナップショット ID)とコンテナのダイジェストが残る。

### 証拠

- docs/evidence/bc9-run1-metrics.json、bc9-run2-metrics.json、bc9-compare.txt

## bc10 特徴量と推論の一致

- [ ] バッチとストリームで計算した特徴量が一致する。オンライン、バッチ、ストリームの3経路の推論が、同じ入力に同じ予測を返す。

- 関係する要件: M2、M3、M9、M10
- 関門: 7

### 検証手順

```bash
# 特徴量の一致(M2 の自動検査)
python ml/tools/feature_parity.py --batch <DATA_LAKE>.features.s1_features_batch \
  --stream <DATA_LAKE>.features.s1_features_stream --window <区間>
# 推論の一致: 固定の入力100件を3経路に通す
python ml/tools/prediction_parity.py --inputs ml/testdata/parity_inputs.jsonl \
  --online http://<推論サーバ>/v1/models/a:predict \
  --batch <DATA_LAKE>.predictions.batch_a --stream <DATA_LAKE>.predictions.stream_a
```

### 期待結果

- 特徴量の差分が0件(許容誤差は ADR で決めた値)。
- 3経路の予測がすべての入力で一致する。

### 証拠

- docs/evidence/bc10-feature-parity.md、bc10-prediction-parity.md

## bc11 継続学習の一周

- [ ] 生成器でデータの分布を変えると、ずれが検知され、再学習、評価、昇格のプルリクエスト、カナリア、昇格まで進む。人の操作は承認だけである。

- 関係する要件: G11、M11、M12、M8、M9、E5
- 関門: 7

### 検証手順

1. `gen run --scenario drift --seed 99` で分布を変える。開始時刻を記録する。
2. ずれの検知、再学習パイプラインの起動、評価の関門の通過を確認する。
   ```bash
   gcloud ai pipeline-jobs list --region=asia-northeast1 --filter='labels.trigger=drift'
   gh pr list --label model-promotion
   ```
3. 昇格プルリクエストを承認してマージし、カナリア → 昇格まで進むことを確認する。
4. 人の操作が承認だけであることを GitHub の監査ログで確認する。

### 期待結果

- 分布変更から昇格まで、人の操作は承認1回だけ。
- 配信設定のモデルの版が新しい版に変わっている。

### 証拠

- docs/evidence/bc11-drift-detected.txt、bc11-pipeline-run.txt、bc11-promotion-pr.txt、bc11-canary-rollout.txt、bc11-github-audit.txt

## bc12 関門の働き

- [ ] わざと劣化させたモデルは評価の関門で止まり、プルリクエストが作られない。

- 関係する要件: M8、G11-R2
- 関門: 7

### 検証手順

```bash
python ml/pipelines/run.py --model A --degrade label-flip:0.3 --trigger manual
gcloud ai pipeline-jobs describe <JOB> --region=asia-northeast1 --format='value(state)'
gh pr list --label model-promotion --search "created:>=<実行時刻>"
```

### 期待結果

- パイプラインの評価段で不合格になり、登録段とプルリクエスト作成段が実行されない。
- テナント別の評価でも劣化が記録されている。
- 実行時刻以降に昇格プルリクエストが0件。

### 証拠

- docs/evidence/bc12-gate-failed.txt、bc12-no-pr.txt、bc12-per-tenant-eval.md

## bc13 説明

- [ ] 第5部と第6部の「記録する設計判断」のすべてに、代替案と不採用の理由が書いてある。

- 関係する要件: 第5部の設計判断6件、第6部の設計判断5件、DL2
- 関門: 8

### 検証手順

```bash
ls docs/adr/05*.md docs/adr/06*.md | wc -l          # 11 以上
grep -L '## 捨てた案とその理由' docs/adr/0[56]*.md   # 空であること
```

### 期待結果

- 11件がそろい、すべてに「選択肢」「捨てた案とその理由」がある。

### 証拠

- docs/evidence/bc13-adr-list.txt

## 関門8の完了定義

- [ ] bc1〜bc13 のすべてにチェックが入っている。
- [ ] 後半のリソースを含めて全体を破棄し、CI からの apply と GitOps だけで作り直せた(docs/evidence/bc-final-rebuild.txt)。
- [ ] 構成図と重要な判断5つの要約で、10分の説明ができる(00-common/05-deliverables.md の DL5)。
