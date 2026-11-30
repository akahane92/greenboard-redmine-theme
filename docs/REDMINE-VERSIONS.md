# 複数の Redmine バージョンでの動作確認

テーマは Redmine 本体のマークアップ（`#content`、`.contextual`、`#query_form`、アイコンスプライトなど）に強く依存しています。
Redmine を更新したときに崩れていないかを、バージョンを並べて確かめるための仕組みです。

## 何を確かめるか

`tests/redmine-versions/` にあります。

| ファイル | 内容 |
|---|---|
| `Dockerfile` | 公式イメージ（または Redmine の開発版のソース）に、テーマ・`redmine_greenboard`・`redmine_issues_panel` を入れたイメージ |
| `seed.rb` | 確認用のデータ（プロジェクト「デモ」、課題 6 件、Wiki、ニュース、フォーラム、作業時間）を作り、テーマを Greenboard にする |
| `smoke.cjs` | Playwright で主要画面を 1280px と 375px で開き、確認する |
| `dom-inventory.cjs` | テーマが参照している Redmine の id・class の一覧と、各バージョンに残っているかの確認 |
| `run.sh` | 上の手順をバージョンごとに順に実行する |

`smoke.cjs` は各画面で次のどれかがあれば失敗にします。

- 画面または画面が読み込むファイル（CSS・JS・画像）が HTTP 400 以上を返す
- JavaScript のエラー（`pageerror`）や `console.error` が出る
- テーマの CSS が読み込まれていない、`theme.js` が動いていない（`window.GB` が無い）
- その画面で Redmine が出すはずの要素（課題一覧なら `table.list.issues`）が無い

開く画面: ログイン、ダッシュボード、プロジェクト一覧、プロジェクトホーム、課題一覧、課題の詳細、課題の追加、ボード、
ガントチャート、カレンダー、ロードマップ、活動、Wiki、Wiki の編集、ニュース、フォーラム、ファイル、作業時間、
プロジェクト設定、検索、個人設定、管理、情報、移行（`redmine_greenboard`）。

あわせて Redmine のログに `FATAL` やテンプレートのエラーが出ていないかも確かめます。

## 対象のバージョン

| 名前 | Redmine | redmine_issues_panel | CI での扱い |
|---|---|---|---|
| `6.0` | 公式イメージ `redmine:6.0` | v1.2.2 | 失敗したら PR も失敗 |
| `6.1` | 公式イメージ `redmine:6.1` | v1.2.2 | 失敗したら PR も失敗 |
| `7.0` | 公式イメージ `redmine:7.0` | v1.2.2 | 失敗したら PR も失敗 |
| `master` | Redmine の開発版（GitHub の `redmine/redmine` の master） | v1.2.2 | PR では失敗しても緑のまま（警告⚠️とサマリーで知らせる）。毎週の定期実行では失敗として出す |
| `7.0-panel-master` | 公式イメージ `redmine:7.0` | 開発版（master） | PR では失敗しても緑のまま（警告⚠️とサマリーで知らせる）。毎週の定期実行では失敗として出す |

開発版は予告なく変わるため、早めに気づくための参考として扱います。対象を増やすときは `run.sh` の `TARGETS` と
`.github/workflows/redmine-versions.yml` の `matrix` に 1 行ずつ足します。

## 動かし方

### 手元で

Docker と Node.js が必要です。

```bash
npm ci                              # リポジトリ直下で（Playwright もここで入ります）
npx playwright install chromium
./tests/redmine-versions/run.sh            # すべての対象
./tests/redmine-versions/run.sh 6.1 7.0    # 指定した対象だけ
```

結果は `test-results/<名前>/` に出ます。

| ファイル | 内容 |
|---|---|
| `*-1280.png`、`*-375.png` | 各画面のスクリーンショット（ページ全体） |
| `report.json` | 画面ごとの結果とエラー |
| `dom-missing.txt` | テーマが参照しているのに、そのバージョンに見当たらない id・class |
| `redmine.log` | Redmine のログ |

`GB_KEEP=1` を付けるとテスト後もコンテナを残します（`http://127.0.0.1:3100`、`admin` / `greenboard-test`。複数の対象を指定したときは 2 つ目から 3101、3102 … の順）。
プロキシの内側で動かすときは `GB_BUILD_ARGS="--network host --build-arg HTTPS_PROXY=..."` で `docker build` に引数を渡せます。

起動済みの Redmine に対して画面の確認だけを行うこともできます（`seed.rb` を実行済みであること）。

```bash
node tests/redmine-versions/smoke.cjs --base http://localhost:3000 --password <admin のパスワード>
```

### CI で

`.github/workflows/redmine-versions.yml` が、テーマ・プラグイン・`src/` を変える PR、`main` への push、
毎週月曜 3:00（日本時間、開発版の変化を拾うため）に動きます。各対象のスクリーンショットとログは、
実行結果の Artifacts（`redmine-<名前>`）からダウンロードできます。

## テーマが依存している Redmine の DOM

`node tests/redmine-versions/dom-inventory.cjs` で、`src/` が参照している Redmine の id・class を、
参照の多い順に一覧にできます（テーマが自分で作る `gb-` などは除きます）。Redmine のソースを渡すと、
そのバージョンに見当たらないものだけを出します。

```bash
node tests/redmine-versions/dom-inventory.cjs --redmine ~/src/redmine     # Redmine のチェックアウト
```

単語として出てくるかどうかで判定するため、「見つかった」からといってマークアップが同じとは限りません。
「見つからない」ものは、その版で名前が変わったか無くなった可能性が高いので、優先して確かめてください。
コントローラ名から作られる `controller-*`・`action-*` や、Rails が作る `new_*`・`edit_*` などの id は、
元になる名前があるかで判定します。

主な依存先は次のとおりです（2026-11 時点、参照回数の多いもの）。

| 分類 | id・class | 主に使うファイル |
|---|---|---|
| 画面の骨組み | `#wrapper`、`#top-menu`、`#header`、`#main`、`#sidebar`、`#sidebar-wrapper`、`#content`、`#footer`、`#loggedas` | `10-global`、`20-header`、`30-sidebar-nav`、`80-shell` |
| メニュー | `#main-menu`、`#admin-menu`、`.flyout-menu`、`#project-jump`、`#quick-search` | `20-header`、`30-sidebar-nav`、`90-admin-settings` |
| 画面の判別 | `body` の `.controller-*`・`.action-*`（`controller-issues`、`controller-issues_panel`、`action-show` など） | ほぼすべて |
| 見出しの操作 | `.contextual`、`.icon`、`.icon-add`、`.icon-del`、`svg.icon-svg`、`#icon-copy-source` | `00-core`、`10-global` |
| 一覧 | `table.list`、`.issues`、`.time-entries`、`.pagination`、`.group`、`.autoscroll`、`.subject`、`.assigned_to` | `15-c-issue-row`、`40-issue-list` |
| 絞り込み | `#query_form`、`#query_form_with_buttons`、`#query_form_content`、`#filters-table`、`.filter`、`#list-definition`、`#columns` | `15-c-filter` |
| 課題の詳細 | `.issue.details`、`.attributes`、`#issue_tree`、`#relations`、`#history`、`.journal`、`#watchers`、`#update`、`#sticky-issue-header` | `50-issue-detail` |
| 課題のフォーム | `#issue-form`、`#all_attributes`、`#attributes`、`.tabular`、`.splitcontent`、`.splitcontentleft`、`.splitcontentright`、`#bulk_edit_form` | `55-issue-form`、`15-c-form` |
| エディタ | `.jstBlock`、`.jstElements`、`.jstb_*`、`.wiki`、`.syntaxhl`、`.attachments_fields` | `15-c-editor`、`65-wiki` |
| ボード | `.issues-panel`、`.issue-card`、`#new-issue-card-modal`、`#issue_panel_issue_description`（`redmine_issues_panel`） | `60-board` |
| ダッシュボード | `#my-page`、`.mypage-box`、`.block`、`#list-definition` | `70-dashboard-project-home` |
| ガント・カレンダー | `#gantt_area`、`.gantt_hdr`、`.gantt_subjects_column`、`.gantt-table`、`table.cal`・`ul.cal` | `75-project-pages` |
| ダイアログ | `#ajax-modal`、`.ui-dialog`、`#context-menu` | `10-global`、`40-issue-list` |
| JavaScript | jQuery（`window.jQuery`、`ajaxComplete`）、`jsToolbar` | `00-core`、`15-c-editor` |
