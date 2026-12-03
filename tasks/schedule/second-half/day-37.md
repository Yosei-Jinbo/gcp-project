# Day 37 — 配信APIのカナリアリリースと学習・評価・登録の部品

- 目安日: 2027-02-02(火) / 後半第3週(区切り2) / 約5h
- 系統: D(第5部)約3h・E(第6部)約2h
- 次の関門: 関門6(2027-02-15)まであと6作業日(今日を含む)
- 配送ルール: 配送経路(E1〜E5)の開通前。手元からの apply は Day 38 までの暫定とし、変更はできるだけプルリクエストで入れる。

## 今日のゴール

配信APIを Cloud Deploy のカナリアリリースで届け、Terraform の apply を承認つきで動かす。ML 側は学習、評価、登録の部品をつないでキャッシュを効かせる。

## 作業

### 系統D: E5 継続的デプロイ(参照: [04-continuous-deploy.md](../../part5-devops/04-continuous-deploy.md))

- [ ] Cloud Deploy のデリバリーパイプラインとターゲットを Terraform で定義する。配信APIはカナリア(例: 25% → 50% → 100%)にする
- [ ] Gateway API の HTTPRoute の重み付けでカナリアを実現する構成を選ぶ
- [ ] CI でビルドしたイメージのダイジェストからリリースを作る。署名(E4)を通ったものだけが対象になる
- [ ] Terraform の apply を GitHub の Environments(必須レビュー)で承認つきにする。plan の成果物を apply で使い回す

### 系統E: M5 パイプライン定義(参照: [02-training-evaluation.md](../../part6-ml/02-training-evaluation.md))

- [ ] 学習の部品(モデル A は分類、モデル B は回帰。表形式で CPU で足りる大きさ)を書く。シードを引数にする
- [ ] 評価の部品で、評価データに対する指標をテナント別にも出す
- [ ] モデルレジストリに登録する部品を書く(この時点では関門なしで登録してよい。関門は Day 38)
- [ ] 各部品のキャッシュが効く条件(入力と引数が同じ)を確かめる

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| infra/platform/clouddeploy.tf、k8s/serving-api/skaffold.yaml | 配信APIのカナリア配備 |
| .github/workflows/terraform-apply.yml | 承認つきの apply |
| ml/pipeline/components/train/、evaluate/、register/ | 学習、評価、登録の部品 |

## 完了条件

- [ ] 配信APIの新しいイメージがカナリアで段階的に配備され、途中で止めると旧版に戻せる
- [ ] main へのマージ後、承認するまで apply が始まらない
- [ ] 同じ引数でパイプラインを2回実行すると、2回目は部品がキャッシュから返る

## 終了時の片付け

- Dataflow のストリーミングジョブをドレインし、GKE の各ノードプールを0台にする([費用の管理](../../00-common/04-cost-management.md))
- Cloud Deploy のリリース中のロールアウトを完了か中止にしておく

## 詰まったとき

- Cloud Deploy と Gateway API の組み合わせで詰まったら、系統E の評価の部品に移る
- 学習部品のコンテナで詰まったら、系統D の承認つき apply を先に仕上げる
