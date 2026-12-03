# 第5部 開発基盤の自動化 / 配送の土台(供給網)

> 出典: gcp-project-all.md 第5部「配送の土台」E4

## このセクションのゴール

コンテナイメージは CI でしかビルドされず、Artifact Registry に SBOM と来歴の証明つきで置かれ、署名される。GKE は署名のないイメージを拒否し、脆弱性スキャンで重大な問題が見つかったイメージはマージの時点で止まる。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| E4 | 供給網 | 必須 | 6h | 6(2027-02-15) | E1、E2、P6、P7 |

## 前提

- seed に Cloud KMS のキーリングがある(P6)。
- GKE クラスタ(P7、E12 の devtools クラスタ)が Terraform で管理されている。
- Artifact Registry を境界の内外どちらに置くかの調査を始めている(10-design-decisions.md の判断5)。

---

## E4 供給網

- 区分: 必須
- 想定工数: 6h
- 関門: 6(2027-02-15)
- 依存: E1、E2、P6、P7

### 目的

後半合格条件「署名の強制」を満たす。エージェントや Renovate が作った変更も、人の変更と同じビルド経路を通らない限り本番に出せないことを、仕組みで保証する。M13 の学習用イメージもこの経路を通す。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| .github/workflows/build-images.yml | イメージのビルド、SBOM、来歴、署名、スキャン待ち |
| infra/platform/artifact_registry.tf | Docker リポジトリ(CMEK、クリーンアップポリシー、脆弱性スキャン有効) |
| infra/platform/binauthz.tf | Binary Authorization のポリシーと attestor |
| infra/bootstrap/kms_signing.tf | 署名用の非対称鍵(`ASYMMETRIC_SIGN`、`EC_SIGN_P256_SHA256`) |
| tools/supply-chain/check_vulns.sh | Artifact Analysis の結果を読み、閾値を超えたら失敗する |
| docs/adr/0504-build-and-sign.md | ビルド基盤と署名方式の判断 |
| docs/adr/0505-artifact-registry-placement.md | Artifact Registry の置き場所 |

GCP 上に作るリソース:

| リソース | Terraform リソース |
| --- | --- |
| Artifact Registry リポジトリ(asia-northeast1、DOCKER 形式) | `google_artifact_registry_repository` |
| 署名鍵 | `google_kms_crypto_key`(purpose = `ASYMMETRIC_SIGN`) |
| Container Analysis のノート | `google_container_analysis_note` |
| attestor | `google_binary_authorization_attestor` |
| Binary Authorization のポリシー | `google_binary_authorization_policy` |
| ビルド用サービスアカウント | `google_service_account`(`sa-image-builder`) |

### 詳細要件

- [ ] E4-R1 ビルド基盤を GitHub Actions(Workload Identity 連携)か Cloud Build のどちらかに決め、ADR 0504 に書く。観点は、境界内に置けるか、SLSA の来歴をどのレベルで自動生成できるか、鍵なしで Artifact Registry に push できるか、費用。どちらでも、手元からの `docker push` はできないよう、Artifact Registry の書き込み権限をビルド用サービスアカウントだけに与える。
- [ ] E4-R2 対象イメージを洗い出す。少なくとも S2 の生成器、配信 API、再処理ワーカー(P8)、Dataflow の Flex テンプレートのランチャ、自作オペレータ(E13)、Renovate の実行イメージ(E7)、学習用イメージ(M5、M6)。ベースイメージは distroless か最小イメージにし、ダイジェストで固定する。
- [ ] E4-R3 イメージのタグは Git のコミット SHA にし、`latest` を使わない。デプロイはダイジェスト(`@sha256:`)で参照する。Artifact Registry のタグを不変(immutable tags)にする。
- [ ] E4-R4 SBOM を作る。`syft`(SPDX または CycloneDX 形式)でイメージから生成し、`cosign attest --type spdxjson` でイメージに添付するか、Artifact Registry の SBOM 機能(`gcloud artifacts sbom export`)を使う。どちらにしたかを記録する。
- [ ] E4-R5 来歴の証明を付ける。GitHub Actions なら `actions/attest-build-provenance` か `slsa-github-generator`、Cloud Build なら組み込みの来歴(SLSA Build L3 相当)を使う。来歴に、ソースのコミット、ワークフロー名、ビルダーの ID が入っていることを確かめる。
- [ ] E4-R6 署名する。cosign で KMS の鍵(`gcpkms://projects/seed/locations/asia-northeast1/keyRings/.../cryptoKeys/image-signer`)を使って署名し、同時に Binary Authorization の attestation を作る(`gcloud container binauthz attestations sign-and-create`)。署名鍵の `cloudkms.signer` は署名用のサービスアカウントだけに与える。
- [ ] E4-R7 脆弱性スキャンの結果を必須チェックにする。Artifact Registry の自動スキャン(On-Demand Scanning か Artifact Analysis)の完了を待ち、`CRITICAL` が1件でもあれば失敗、`HIGH` は修正版がある場合だけ失敗、という閾値を決める。チェック名を `image-scan` にし、E1 の必須チェックに追加する。attestation は、スキャンに合格したイメージにだけ付ける。
- [ ] E4-R8 Binary Authorization を設定する。
  - platform と devtools の GKE クラスタで `binauthz_evaluation_mode = PROJECT_SINGLETON_POLICY_ENFORCE` を有効にする
  - 既定ルールは `REQUIRE_ATTESTATION`、`ENFORCED_BLOCK_AND_AUDIT_LOG`、attestor は E4-R6 のもの
  - システムイメージ(`gke.gcr.io` など)は `globalPolicyEvaluationMode = ENABLE` で許可する。それ以外の除外パターンは原則置かない
  - 緊急時のブレークグラス(注釈 `alpha.image-policy.k8s.io/break-glass`)を使った場合に監査ログからアラートを出す
- [ ] E4-R9 Artifact Registry のクリーンアップポリシーで、タグなしのイメージを一定期間(例: 14日)で消す。費用と、ロールバックに必要な世代数のつり合いで期間を決める。
- [ ] E4-R10 Artifact Registry を境界の内側(platform か data-proc)と外側(devtools)のどちらに置くかを決める。境界の外のビルド環境から内側に push する場合、内側の GKE が外側から pull する場合に必要な上り・下りルールを洗い出し、ADR 0505 に書く。

### 受け入れ基準

- [ ] ビルドしたイメージに署名と SBOM と来歴が付いている(`cosign verify --key gcpkms://...`、`cosign verify-attestation`、`gcloud artifacts docker images describe --show-provenance --show-sbom-references`)。
- [ ] 署名のないイメージ(例: 手元でタグだけ付けた公開イメージ)を `kubectl run` すると、`denied by attestor` のエラーで拒否される。
- [ ] 拒否が Cloud Audit Logs に残る。
- [ ] 既知の脆弱性を含む古いベースイメージで PR を出すと `image-scan` が失敗し、マージできない。
- [ ] ビルド用以外の ID で `docker push` すると権限エラーになる。

### 証拠

- docs/evidence/E4-signed-image.txt: `cosign verify` と `verify-attestation` の出力
- docs/evidence/E4-unsigned-denied.txt: 署名のないイメージの拒否
- docs/evidence/E4-image-scan-failed.png: 脆弱性で止まった PR

### 関連する設計判断

- docs/adr/0504-build-and-sign.md
- docs/adr/0505-artifact-registry-placement.md(10-design-decisions.md の判断5)

### 注意点

- Binary Authorization はイメージをダイジェストで評価する。タグで指定したマニフェストは評価できずに拒否されることがあるので、Kustomize の `images:` でダイジェストに置き換える。
- Dataflow のワーカーイメージ(Flex テンプレートのカスタムコンテナ)は GKE の Binary Authorization の対象外。Dataflow 側で何を担保するかを書く。
- 脆弱性スキャンは push 後に非同期で走る。結果を待つ時間の上限(例: 10分)を決め、待ち切れなかった場合は失敗として扱う。
