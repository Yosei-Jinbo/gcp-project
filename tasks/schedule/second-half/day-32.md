# Day 32 — パス別 CI(Terraform・Go)と学習データの実装

- 目安日: 2027-01-21(木) / 後半第1週(区切り1) / 約5h
- 系統: D(第5部)約3h・E(第6部)約2h
- 次の関門: 関門6(2027-02-15)まであと11作業日(今日を含む)
- 配送ルール: 配送経路(E1〜E5)の開通前。手元からの apply は Day 38 までの暫定とし、変更はできるだけプルリクエストで入れる。

## 今日のゴール

変更されたパスに応じて必要な検査だけが走る CI の骨組みを作り、Terraform と Go の検査を必須チェックにする。ML 側は学習データを SQL で作る。

## 作業

### 系統D: E2 CI(参照: [01-repo-ci.md](../../part5-devops/01-repo-ci.md))

- [ ] パスの変更検出(例: dorny/paths-filter か自前のスクリプト)で、infra/、generator/、agents/、pipelines/、dataform/、ml/ ごとにジョブを分ける
- [ ] Terraform: terraform fmt -check、validate、tflint、trivy config(または checkov)、層ごとの plan。plan の結果をプルリクエストにコメントする
- [ ] Go: golangci-lint と go test -race -cover。generator/ と agents/ の両方を対象にする
- [ ] どのパスも変わらないときに必須チェックが「保留」で止まらないよう、集約ジョブ(ci-gate)を1つ置いて必須チェックはそれだけにする
- [ ] Workload Identity 連携の属性条件が、プルリクエスト(plan)と main(apply)で別のサービスアカウントになっているかを確かめる

### 系統E: M1 学習データ(参照: [01-features-data.md](../../part6-ml/01-features-data.md))

- [ ] モデル A の学習データを作る SQL を Dataform か ml/ 配下の SQL で書く。特徴量は直近のECNマーク率、CNP率、キュー長
- [ ] モデル B の学習データを作る。テナント、モデル、負荷、輻輳指標を、予測時点より前の値だけで結合する
- [ ] 予測時点より後の値が混ざっていないかを検査するアサーションを書く
- [ ] 学習用と評価用の分割を時刻で切る(無作為分割にしない)

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| .github/workflows/ci.yml | パス別のジョブと集約ジョブ ci-gate |
| .tflint.hcl、.golangci.yml | 静的解析の設定 |
| ml/features/sql/ または dataform/definitions/ml/ | モデル A・B の学習データ |

## 完了条件

- [ ] infra/ だけを変えたプルリクエストで、Go のジョブが走らない
- [ ] 書式の崩れた .tf を含むプルリクエストが ci-gate で落ちる
- [ ] 学習データの未来情報アサーションが通る。わざと未来の値を混ぜると落ちる

## 終了時の片付け

- Dataflow のストリーミングジョブをドレインし、GKE の各ノードプールを0台にする([費用の管理](../../00-common/04-cost-management.md))
- 学習データ作成で大きなテーブルを作った場合は有効期限を付ける

## 詰まったとき

- plan の権限で詰まったら、系統E のアサーション作りに移る
- 学習データの正解の結合で詰まったら、系統D の Go の検査を先に仕上げる
