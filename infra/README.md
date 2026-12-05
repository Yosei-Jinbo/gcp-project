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
