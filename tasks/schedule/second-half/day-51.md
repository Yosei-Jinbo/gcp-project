# Day 51 — 境界内の開発環境と継続学習の契機

- 目安日: 2027-03-06(土) / 後半第7週(区切り4) / 約5h
- 系統: D(第5部)約2.5h・E(第6部)約2.5h
- 次の関門: 関門7(2027-03-15)まであと4作業日(今日を含む)
- 配送ルール: Day 38 で配送経路(E1〜E5)が開通済み。main への変更はすべてプルリクエスト経由にする。コンソール操作(調査を除く)と手元からの apply はしない。

## 今日のゴール

Cloud Workstations を境界の中に用意し、人とエージェントが同じイメージ定義を使うようにする。ML 側は学習と推論の権限と境界を点検し、定期実行とずれの検知の2つを再学習の契機にする。

## 作業

### 系統D: E17 開発環境(参照: [08-devenv-metrics.md](../../part5-devops/08-devenv-metrics.md))

- [ ] Cloud Workstations のクラスタと構成を Terraform で作る。境界の中のプロジェクトに置き、外部IPなし、無操作での自動停止を短くする
- [ ] 開発用のカスタムイメージを1つの Dockerfile で定義し、CI で事前にビルドする(E4 の供給網を通す)
- [ ] 同じイメージ定義をエージェントの作業 Pod のベースにも使う。差分はエントリポイントだけにする

### 系統E: M14 権限と境界(参照: [04-monitoring-continuous-training.md](../../part6-ml/04-monitoring-continuous-training.md))

- [ ] 学習、パイプライン、推論のサービスアカウントがそれぞれ専用で、余分な権限がないことを IAM の推奨事項と照らして点検する
- [ ] モデルの成果物(Cloud Storage とモデルレジストリ)が CMEK で暗号化されていることを確かめる
- [ ] 学習と推論がすべて境界の中のプロジェクトで動いていることを確かめる

### 系統E: M12 継続学習(参照: [04-monitoring-continuous-training.md](../../part6-ml/04-monitoring-continuous-training.md))

- [ ] 定期実行(週1回など)の契機を Cloud Scheduler かパイプラインのスケジュールで作る
- [ ] ずれの検知(Day 50)がしきい値を超えたら、Pub/Sub 経由で再学習を起動する

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| infra/devtools/workstations.tf(置き場所は判断して記録) | Cloud Workstations のクラスタと構成 |
| images/dev/Dockerfile | 人とエージェントが共有するイメージ定義 |
| ml/triggers/ | 定期実行とずれの検知による再学習の起動 |

## 完了条件

- [ ] Workstation が境界の中で起動し、無操作で自動停止する
- [ ] エージェントの作業 Pod と Workstation のイメージが同じ定義から作られている
- [ ] ずれの検知が再学習のパイプライン実行を起動する

## 終了時の片付け

- Dataflow のストリーミングジョブをドレインし、platform と devtools の GKE ノードプールを0台にする([費用の管理](../../00-common/04-cost-management.md))
- Workstation を停止する

## 詰まったとき

- Workstations を境界内に置く構成で詰まったら、違反ログを確かめるあいだ系統E に移る
- 再学習の起動で詰まったら、系統D のイメージ共有を仕上げる
