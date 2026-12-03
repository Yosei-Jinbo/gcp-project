# 第1部 プラットフォーム基盤 / 組織とフォルダ

> 出典: gcp-project-all.md 第1部「必須要件」P1

## このセクションのゴール

空の組織に、5フォルダと7プロジェクトを Terraform だけで作る。プロジェクト作成は自作モジュール1つに集約し、`terraform destroy` → `terraform apply` で同じ構成に戻せる状態にする。以降のすべての部はこのプロジェクト群の上に載る。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| P1 | 組織とフォルダ | 必須 | 2h | 1(2026-12-09) | 00-common/01-prerequisites.md(組織、課金アカウント) |

## 前提

- Cloud Identity Free で組織が作成済みで、組織ID と課金アカウントIDが分かっている。
- 作業者のユーザーに、組織レベルで `roles/resourcemanager.organizationAdmin`、`roles/resourcemanager.folderCreator`、`roles/resourcemanager.projectCreator`、`roles/billing.user` が付いている(seed を作るまでの一時的な権限。seed 完成後に CI のサービスアカウントへ移す)。
- プロジェクト数の上限が7以上ある(`gcloud alpha billing accounts projects list` で既存の紐づけ数を確認し、足りなければ早めに引き上げ申請)。

## P1 組織とフォルダ

- 区分: 必須
- 想定工数: 2h
- 関門: 1(2026-12-09)
- 依存: なし(最初に着手する)

### 目的

フォルダ単位で組織ポリシー、階層型ファイアウォールポリシー(N9)、IAM を継承させるための器を作る。プロジェクトの役割(処理と保存の分離、境界の内外)をフォルダとプロジェクトの切り方で表す。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/modules/project/main.tf | プロジェクト作成の自作モジュール本体 |
| infra/modules/project/variables.tf | 入力: name、folder_id、billing_account、labels、activate_apis、shared_vpc_host / service の別、default_service_account の扱い |
| infra/modules/project/outputs.tf | 出力: project_id、project_number、主要サービスエージェントのメールアドレス |
| infra/modules/project/versions.tf | provider のバージョン固定 |
| infra/modules/project/README.md | 入出力の説明と利用例 |
| infra/bootstrap/folders.tf | 5フォルダの定義 |
| infra/bootstrap/projects.tf | seed を含む7プロジェクトをモジュール呼び出しで作る(seed 以外は platform 層に分けてもよい。分けた場合は理由を ADR-0102 に書く) |

GCP 上に作るリソース:

| リソース | Terraform リソース名 | 個数 |
| --- | --- | --- |
| フォルダ(bootstrap、platform、data、devtools、external) | `google_folder` | 5 |
| プロジェクト(seed、net-host、platform、data-proc、data-lake、devtools、external) | `google_project` | 7 |
| API の有効化 | `google_project_service` | プロジェクトごとに必要分 |
| 既定のサービスアカウントの無効化 | `google_project_default_service_accounts`(action = "DISABLE" か "DEPRIVILEGE") | 7 |
| 課金予算(初日の作業と共通) | `google_billing_budget` | 1 |

フォルダとプロジェクトの対応は課題書の「プロジェクト構成」表に従う。

| プロジェクト | フォルダ | 境界 |
| --- | --- | --- |
| seed | bootstrap | 外 |
| net-host | platform | 内 |
| platform | platform | 内 |
| data-proc | data | 内 |
| data-lake | data | 内 |
| devtools | devtools | 外 |
| external | external | 外 |

### 詳細要件

- [ ] P1-R1 フォルダ5つを `google_folder` で組織直下に作る。表示名は課題書の名前(bootstrap、platform、data、devtools、external)をそのまま使う。
- [ ] P1-R2 プロジェクトIDは全世界で一意なので、`<接頭辞>-<役割>` の形にする。接頭辞は変数 `project_prefix` で受け、ランダム接尾辞(`random_id`)を付けるかどうかを決める。X10 の再構築では削除済みプロジェクトIDが30日間再利用できないため、接尾辞を変えられる設計にする。
- [ ] P1-R3 プロジェクト作成は `infra/modules/project` の1モジュールに集約する。モジュール外で `google_project` を直接書かない(受け入れ基準で grep する)。
- [ ] P1-R4 モジュールは `activate_apis` を受け取り、`google_project_service` で有効化する。`disable_on_destroy = false` にするかどうかを決め、理由をモジュールの README に書く(再構築時の API 再有効化待ちとのつり合い)。
- [ ] P1-R5 モジュールは `auto_create_network = false` を設定し、デフォルトネットワークを作らない(P4 の組織ポリシーと二重に守る)。
- [ ] P1-R6 既定の Compute Engine サービスアカウントは使わない。`google_project_default_service_accounts` で無効化するか権限を剥がす。どちらにするかを決める(GKE や Dataflow が既定 SA を前提にしないことを P5 で確認する)。
- [ ] P1-R7 全プロジェクトに共通ラベルを付ける。最低限 `env`、`owner`、`component`、`boundary`(inside / outside)、`cost-center`。ラベルは E6 のポリシー検査(ラベル必須)と X5 の費用配賦で使うので、ここで値の一覧を決めて `infra/modules/project/README.md` に書く。
- [ ] P1-R8 各プロジェクトで有効化する API の一覧を、そのプロジェクトに置くもの(課題書の表)から決めて表にする。例: data-proc は pubsub、managedkafka、dataflow、dataproc、composer、datastream、aiplatform。data-lake は bigquery、storage、bigtableadmin、dataplex、datacatalog、dlp。
- [ ] P1-R9 プロジェクトに課金アカウントを紐づける。課金アカウントIDは変数で受け、コードに直書きしない。
- [ ] P1-R10 `deletion_policy`(provider v6 以降。旧版は `skip_delete`)の値を決める。X10 で全破棄するため、本番相当でも PREVENT にしない代わりに、seed だけは削除保護をかける。
- [ ] P1-R11 モジュールの出力に project_number を含め、後続層(network、platform、data)がサービスエージェントの ID(`service-<number>@...`)を組み立てられるようにする。

### 受け入れ基準

- [ ] `gcloud resource-manager folders list --organization=<ORG_ID>` で5フォルダが表示される。
- [ ] `gcloud projects list --filter="parent.id=<FOLDER_ID>"` をフォルダごとに実行し、表のとおりの所属になっている。
- [ ] `grep -rn 'resource "google_project"' infra/ | grep -v infra/modules/project` の結果が0件。
- [ ] `gcloud compute networks list --project=<各プロジェクト>` で default ネットワークが0件。
- [ ] `gcloud projects describe <PROJECT> --format="value(labels)"` で全プロジェクトに必須ラベルが付いている。
- [ ] `terraform plan` を2回続けて実行し、2回目に差分が出ない(冪等)。
- [ ] 検証用プロジェクトを1つモジュールで追加し、`terraform destroy -target` で消えることを確かめてから戻す。

### 証拠

- docs/evidence/P1-folders-projects.txt: フォルダ一覧とプロジェクト一覧のコマンド出力
- docs/evidence/P1-module-only.txt: grep の結果(0件)
- docs/evidence/P1-plan-idempotent.txt: 2回目の plan の "No changes" 出力

### 関連する設計判断

- docs/adr/0101-project-and-folder-layout.md: 処理(data-proc)と保存(data-lake)を分けた理由、devtools と external を境界外に置く理由
- docs/adr/0102-project-module-design.md: モジュールの入出力、ID の命名、API の destroy 時の扱い

### 注意点

- プロジェクトの削除は30日間の保留状態になり、その間は同じIDを使えず、プロジェクト数の上限にも数えられる。X10 の再構築を見越して接尾辞を変えられるようにしておく。
- `google_project` の `folder_id` は `folders/123` ではなく数値だけを渡す(`google_folder.x.folder_id` を使う)。
- 課金アカウントを組織で作っていない場合(個人の課金アカウント)、`roles/billing.user` を課金アカウント側で付与する必要がある。
- Cloud Identity Free のユーザー数上限(初期50)は課題の範囲では問題にならないが、テスト用の利用者(テナントAの利用者、権限のない利用者など D27、D28 で使う)を何人作るかを先に決めておく。
