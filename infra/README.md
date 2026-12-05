# infra

Terraform の設定を4つの層に分ける(P2)。層ごとに状態と実行用 SA を分け、層の間は出力値だけでつなぐ。

## 状態の置き場所

- バケット: `gs://gtp-seed-aoyc-tfstate`(seed、asia-northeast1、バージョニング有効、均一なアクセス制御)
- 層ごとに backend の `prefix` を分ける。prefix は層のディレクトリ名と同じにする。

| 層 | ディレクトリ | backend の prefix | 状態ファイル |
| --- | --- | --- | --- |
| bootstrap | `infra/bootstrap/` | `bootstrap` | `gs://gtp-seed-aoyc-tfstate/bootstrap/default.tfstate` |
| network | `infra/network/` | `network` | `gs://gtp-seed-aoyc-tfstate/network/default.tfstate` |
| platform | `infra/platform/` | `platform` | `gs://gtp-seed-aoyc-tfstate/platform/default.tfstate` |
| data | `infra/data/` | `data` | `gs://gtp-seed-aoyc-tfstate/data/default.tfstate` |

```hcl
# infra/<層>/versions.tf
backend "gcs" {
  bucket = "gtp-seed-aoyc-tfstate"
  prefix = "<層>"   # backend の中では変数を使えないので直接書く
}
```

## apply の順番

- 作るとき: bootstrap → network → platform → data
- 消すとき: data → platform → network → bootstrap(逆順)

bootstrap 層を最初に作る手順は `docs/runbook.md` の「3.1 bootstrap 層」を参照。

## 層の間の受け渡し

- 後の層は, 前の層の出力を `terraform_remote_state` で読む. プロジェクト ID やサブネットを直書きしない.

| 出す層 | 出力 | 読む層 |
| --- | --- | --- |
| bootstrap | `project_ids`, `project_numbers` | network(以降 platform, data も) |
| network | `network_self_link`, `subnets`(self_link, region, セカンダリ範囲名) | platform(GKE), data(Dataflow) |

- network 層の provider は quota project を net-host にする(`billing_project`). seed にすると, seed で Compute API を有効にする必要が出る.
