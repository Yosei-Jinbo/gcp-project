# Day 04 — 鍵なしの CI と組織ポリシー

- 目安日: 2026-12-08(火) / 第1週 / 約5h
- 系統: A(第1部)・B(第2部)
- 次の関門: 関門1(2026-12-09)まで今日を含めて2作業日

## 今日のゴール

GitHub Actions が Workload Identity 連携で認証し、プルリクエストで plan、main へのマージで apply が動く。6つの組織ポリシーが強制され、外部IPと鍵の作成が拒否される。

## 作業

### 系統A: P3 鍵なしのCI(参照: ../../part1-platform/02-terraform-layers-ci.md)
- [ ] P3-R* seed に Workload Identity プールと GitHub の OIDC プロバイダを作る。属性条件でリポジトリと参照ブランチを絞る
- [ ] plan 用(読み取り中心)と apply 用(変更可能)のサービスアカウントを分け、apply 用は main の push だけが借用できるようにする
- [ ] .github/workflows/terraform.yml を書く。プルリクエストで4層の plan、main へのマージで apply。層の順序(bootstrap → network → platform → data)を守る

### 系統A: P4 組織ポリシー(参照: ../../part1-platform/03-org-policy-iam.md)
- [ ] P4-R* 組織に6つの制約を強制する: サービスアカウント鍵の作成禁止、VM の外部IP禁止、デフォルトネットワークの作成スキップ、ロケーションを東京と大阪に制限、バケットの均一なアクセス制御、OS Login 必須
- [ ] ロケーション制限で global リソースや課金エクスポートが拒否されないかを確かめ、必要な値グループを記録する

### 系統B: N2 Shared VPC(権限)(参照: ../../part2-network/01-address-plan-shared-vpc.md)
- [ ] N2-R* サブネット単位で `compute.networkUser` を与える。platform には GKE 用、data-proc には Dataflow 用のサブネットだけ
- [ ] GKE と Dataflow のサービスエージェントに必要な権限(ホストサービスエージェントユーザーなど)を調べて一覧にし、Terraform に入れる

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| Workload Identity プール、プロバイダ | seed |
| sa-tf-plan、sa-tf-apply | CI 用サービスアカウント |
| .github/workflows/terraform.yml | plan / apply の CI |
| infra/bootstrap/org-policies.tf | 6つの組織ポリシー |
| サブネット単位の IAM | net-host |

## 完了条件

- [ ] テスト用のプルリクエストで plan が動き、結果がプルリクエストにコメントされる。マージで apply が動く
- [ ] 属性条件外のリポジトリやブランチからの認証が失敗する
- [ ] `gcloud iam service-accounts keys create` が組織ポリシーで拒否される
- [ ] 外部IPつきの VM を作ろうとすると拒否される(拒否メッセージを docs/evidence/ に保存)

## 終了時の片付け

- 拒否の確認で作りかけたリソースが残っていないことを確かめる。課金リソースはない

## 詰まったとき

- 属性条件の書き方で止まったら、系統B の N1 の文書(docs/ip-plan.md)の大阪側を詰める
