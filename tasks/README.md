# GCP総合課題 詳細要件・作業計画 インデックス

出典は [gcp-project-all.md](./gcp-project-all.md)(課題書本体)です。このディレクトリは、課題書の各項目を「何を作れば完了か」まで分解した詳細要件と、日ごとの作業計画を置きます。課題書と食い違う場合は課題書を優先します。

## 期間と関門

| 区分 | 期間 | 想定工数 | 作業日 |
| --- | --- | --- | --- |
| 前半(第1部〜第4部) | 2026-12-03(木)〜2027-01-18(月) | 150h | Day 01〜Day 30(1日あたり約5h) |
| 後半(第5部・第6部・最終検証) | 2027-01-19(火)〜2027-03-31(水) | 150h | Day 31〜Day 60(1日あたり約5h) |

| 関門 | 日付 | 内容 |
| --- | --- | --- |
| 1 | 2026-12-09 | 最短経路が通る |
| 2 | 2026-12-23 | 閉域で全取り込みが通る |
| 3 | 2027-01-06 | 前半の必須要件がすべて動く |
| 4 | 2027-01-13 | 第4部が終わる |
| 5 | 2027-01-18 | 前半の合格条件を通過する |
| 6 | 2027-02-15 | 変更がプルリクエストだけで届き、学習が一周する |
| 7 | 2027-03-15 | 後半の必須要件がすべて動く |
| 8 | 2027-03-31 | 最終の合格条件を通過する |

系統の呼び方は次のとおりです。

- 前半: 系統A = プラットフォーム(第1部)、系統B = ネットワーク(第2部)、系統C = データ(第3部)。第6週から第4部(統合と最適化)で全系統をまたぐ。
- 後半: 系統D = 開発自動化(第5部)、系統E = ML(第6部)。2週間をひと区切りにする。

## ディレクトリ構成

```
tasks/
├── README.md                     … この索引と書式の約束
├── gcp-project-all.md            … 課題書本体(出典)
├── 00-common/                    … 全部に共通する前提
│   ├── 01-prerequisites.md       … 始める前に必要なもの、初日の作業、製品名の読み替え
│   ├── 02-generator.md           … データ生成器(G1〜)と正解データ
│   ├── 03-global-rules.md        … 全体ルール、7プロジェクト、境界、データ経路、命名とラベル
│   ├── 04-cost-management.md     … 予算、使う日だけ作るリソース、毎日の破棄
│   └── 05-deliverables.md        … リポジトリ構成、ADRの書式、証拠の残し方、runbook
├── part1-platform/               … 第1部 プラットフォーム基盤(P1〜P12)
├── part2-network/                … 第2部 ネットワーク(N1〜N17)
├── part3-data/                   … 第3部 データ分析基盤(D1〜D34)
├── part4-optimization/           … 第4部 統合と最適化(X1〜X11)
├── part5-devops/                 … 第5部 開発基盤の自動化(E1〜E20)
├── part6-ml/                     … 第6部 MLパイプライン(M1〜M17)
├── acceptance/                   … 合格条件(前半15項目、後半13項目)の検証手順
└── schedule/                     … 日ごとの作業計画
    ├── README.md                 … 週と関門の対応、工数配分、Day一覧
    ├── first-half/day-01.md 〜 day-30.md
    └── second-half/day-31.md 〜 day-60.md
```

### 各部のファイル(セクション単位)

| 部 | ファイル | 対象要件 |
| --- | --- | --- |
| 第1部 | part1-platform/01-org-folders-projects.md | P1 |
| | part1-platform/02-terraform-layers-ci.md | P2、P3 |
| | part1-platform/03-org-policy-iam.md | P4、P5 |
| | part1-platform/04-kms-cmek.md | P6 |
| | part1-platform/05-gke-cluster-workloads.md | P7、P8、P9 |
| | part1-platform/06-monitoring.md | P10 |
| | part1-platform/07-advanced.md | P11、P12(発展) |
| | part1-platform/08-design-decisions.md | 記録する設計判断 |
| 第2部 | part2-network/01-address-plan-shared-vpc.md | N1、N2 |
| | part2-network/02-hybrid-vpn-dns.md | N3、N4、N5 |
| | part2-network/03-private-service-connect.md | N6、N7 |
| | part2-network/04-datastream-connectivity.md | N8 |
| | part2-network/05-firewall-nat.md | N9、N10 |
| | part2-network/06-vpc-service-controls.md | N11 |
| | part2-network/07-flowlogs-connectivity-tests.md | N12、N13 |
| | part2-network/08-advanced.md | N14〜N17(発展) |
| | part2-network/09-design-decisions.md | 記録する設計判断 |
| 第3部 | part3-data/01-ingestion.md | D1〜D6 |
| | part3-data/02-stream-processing.md | D7〜D13 |
| | part3-data/03-lakehouse-batch.md | D14〜D18 |
| | part3-data/04-transform-orchestration.md | D19〜D22 |
| | part3-data/05-serving-consumption.md | D23〜D26 |
| | part3-data/06-governance.md | D27〜D31 |
| | part3-data/07-advanced.md | D32〜D34(発展) |
| | part3-data/08-design-decisions.md | 記録する設計判断 |
| 第4部 | part4-optimization/01-dataflow-optimization.md | X1、X2 |
| | part4-optimization/02-bigquery-optimization.md | X3、X4、X5 |
| | part4-optimization/03-schema-evolution.md | X6 |
| | part4-optimization/04-network-cost-freshness.md | X7、X8 |
| | part4-optimization/05-least-privilege-rebuild.md | X9、X10 |
| | part4-optimization/06-advanced.md | X11(発展) |
| 第5部 | part5-devops/01-repo-ci.md | E1、E2 |
| | part5-devops/02-preview-env.md | E3 |
| | part5-devops/03-supply-chain.md | E4 |
| | part5-devops/04-continuous-deploy.md | E5 |
| | part5-devops/05-policy-as-code.md | E6 |
| | part5-devops/06-auto-pr.md | E7〜E11 |
| | part5-devops/07-agent-platform.md | E12〜E16 |
| | part5-devops/08-devenv-metrics.md | E17、E18 |
| | part5-devops/09-advanced.md | E19、E20(発展) |
| | part5-devops/10-design-decisions.md | 記録する設計判断 |
| 第6部 | part6-ml/01-features-data.md | M1〜M4 |
| | part6-ml/02-training-evaluation.md | M5〜M8 |
| | part6-ml/03-serving.md | M9、M10 |
| | part6-ml/04-monitoring-continuous-training.md | M11〜M14 |
| | part6-ml/05-advanced.md | M15〜M17(発展) |
| | part6-ml/06-design-decisions.md | 記録する設計判断 |
| 合格条件 | acceptance/01-first-half.md | 前半15項目 |
| | acceptance/02-second-half.md | 後半13項目 |

## 書式の約束

### セクションファイル(partN-*/NN-*.md)

文体は常体(「〜する」「〜である」)。1ファイルは200〜400行を目安にし、800行を超えない。冒頭は次の形にそろえます。

```markdown
# 第N部 <部名> / <セクション名>

> 出典: gcp-project-all.md 第N部「<見出し>」<要件ID>

## このセクションのゴール
(2〜4行。完了した状態を1文で言えるように書く)

## 対象要件
| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |

## 前提
(先に終わっている必要がある要件、用意済みのリソース)
```

要件ごとに次の見出しで書きます。課題書の文言を言い換えるだけで終わらせず、作るリソース、ファイル、設定値の決め方まで落とします。

```markdown
## P1 組織とフォルダ

- 区分: 必須 / 発展
- 想定工数: 3h
- 関門: 1(2026-12-09)
- 依存: なし

### 目的
(なぜ必要か。後続のどの要件が使うか)

### 作成するもの
| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/modules/project/ | プロジェクト作成の自作モジュール |

GCP 上に作るリソース(リソース種別と Terraform のリソース名)も列挙する。

### 詳細要件
- [ ] P1-R1 〜する。(1行1要件。決めるべき値は「決め方」まで書く)
- [ ] P1-R2 …

### 受け入れ基準
- [ ] 確認コマンド(gcloud / bq / kubectl / terraform など)と期待する結果
- [ ] 失敗させる確認(拒否されるべき操作が拒否されること)も入れる

### 証拠
- docs/evidence/<ファイル名>: 残す出力や画面の記録

### 関連する設計判断
- docs/adr/NNNN-<slug>.md(書く場合)

### 注意点
(詰まりやすい点、費用、旧名称の Terraform リソース名など)
```

要件番号は `<要件ID>-R<連番>` とし、受け入れ基準や Day ファイルから参照できるようにします。

### 設計判断ファイル(NN-design-decisions.md)

課題書の「記録する設計判断」1件ごとに、ADR を書くための調査項目を並べます。ADR そのものは提出リポジトリの docs/adr/ に書くので、ここでは「比べる選択肢」「確かめる事実と方法」「判断の観点」「ADR のファイル名」「見直す条件の例」を書きます。結論は書きません。

### Day ファイル(schedule/*/day-NN.md)

```markdown
# Day NN — <その日の主題>

- 目安日: 2026-12-03(木) / 第1週 / 約5h
- 系統: A(第1部)・C(第3部)
- 次の関門: 関門1(2026-12-09)まであと N 作業日

## 今日のゴール
(1〜3行。終わったときに何が動いているか)

## 作業
### 系統A: <要件ID と名称>(参照: ../../part1-platform/01-org-folders-projects.md)
- [ ] 手順(要件番号 P1-R1 などを添える)

## 今日作るもの
| パス / リソース | 内容 |

## 完了条件
- [ ] 確認方法と期待結果

## 終了時の片付け
(費用のかかるリソースのうち、今日破棄するもの)

## 詰まったとき
(半日詰まったら移る先の作業)
```

### 共通のルール(課題書から)

- リソースは Terraform で作る。コンソールは調査だけに使う。
- サービスアカウント鍵を1つも作らない。VM、GKE ノード、Dataflow ワーカーに外部IPを付けない。
- 主リージョンは asia-northeast1、副リージョンは asia-northeast2。
- 「発展」は任意。それ以外はすべて必須。
- 第5部の配送経路が動いたあとは、main への変更をすべてプルリクエスト経由にする。
- 作業を終える日は、費用のかかるリソースを破棄してから終える。
