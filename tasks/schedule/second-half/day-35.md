# Day 35 — イメージのビルド、署名、脆弱性スキャンと特徴量ストア

- 目安日: 2027-01-28(木) / 後半第2週(区切り1) / 約5h
- 系統: D(第5部)約3h・E(第6部)約2h
- 次の関門: 関門6(2027-02-15)まであと8作業日(今日を含む)
- 配送ルール: 配送経路(E1〜E5)の開通前。手元からの apply は Day 38 までの暫定とし、変更はできるだけプルリクエストで入れる。

## 今日のゴール

コンテナイメージを CI でビルドして Artifact Registry に置き、SBOM と来歴の証明を付けて署名する。脆弱性スキャンの結果を必須チェックにする。ML 側は特徴量ストアのオフラインとオンラインを用意する。

## 作業

### 系統D: E4 供給網(参照: [03-supply-chain.md](../../part5-devops/03-supply-chain.md))

- [ ] Artifact Registry のリポジトリを Terraform で作る(CMEK、置き場所は境界の内か外かを判断して記録)
- [ ] 生成器、配信API、再処理ワーカーのイメージを CI でビルドし、ダイジェストで参照する
- [ ] SBOM(SPDX か CycloneDX)を生成し、イメージに添付する
- [ ] 来歴の証明(SLSA provenance)を生成する。Cloud Build を使うか GitHub Actions の仕組みを使うかを選ぶ
- [ ] Cloud KMS の鍵で署名し、Binary Authorization の証明書(attestation)を作る。鍵はサービスアカウント鍵ではなく Workload Identity 連携で使う
- [ ] Artifact Analysis の脆弱性スキャン結果を読み、重大度の基準を超えたら落ちるジョブを ci-gate に入れる

### 系統E: M3 特徴量ストア(参照: [01-features-data.md](../../part6-ml/01-features-data.md))

- [ ] オフラインの特徴量テーブル(BigQuery)を M1 の SQL から作る
- [ ] オンラインの特徴量を Bigtable に書く。行キーはエンティティIDと時刻
- [ ] Gemini Enterprise Agent Platform の特徴量ストア機能に特徴量を登録する(Terraform のリソース名は旧名の vertex_ai_* が残る点に注意)
- [ ] オンラインで特徴量を取得するサンプルを書く

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| infra/platform/artifact_registry.tf | Artifact Registry と CMEK |
| .github/workflows/build.yml | ビルド、SBOM、来歴、署名、スキャン |
| ml/features/store/ | 特徴量ストアの登録とオンライン取得のサンプル |

## 完了条件

- [ ] Artifact Registry のイメージに SBOM、来歴、署名が付いている(gcloud artifacts docker images describe で確認)
- [ ] 重大な脆弱性を含むベースイメージに替えると、必須チェックが落ちる
- [ ] オンライン取得のサンプルが Bigtable の最新の特徴量を返す

## 終了時の片付け

- Dataflow のストリーミングジョブをドレインし、GKE の各ノードプールを0台にする([費用の管理](../../00-common/04-cost-management.md))
- Bigtable を今日以降すぐ使わないなら破棄する(データは生成器で入れ直す)

## 詰まったとき

- 来歴の証明の仕組みで詰まったら、署名とスキャンを先に通し、系統E の特徴量ストアに移る
- 特徴量ストアの登録で詰まったら、系統D の脆弱性スキャンのしきい値を詰める
