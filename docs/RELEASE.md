# リリースの手順

テーマ（`themes/greenboard`）とプラグイン（`plugins/redmine_greenboard`）は、同じバージョン番号で一緒にリリースします。
番号は [セマンティック バージョニング](https://semver.org/lang/ja/) に従います。

- 機能の追加や、見た目が変わる変更があるとき: マイナー（0.5.0 → 0.6.0）
- 不具合の修正だけのとき: パッチ（0.5.0 → 0.5.1）
- 1.0.0 になるまでは、設定や移行機能の互換が崩れる変更もマイナーで上げます。CHANGELOG にそう書きます

## 手順

1. **CHANGELOG を書く**: 前のタグからの変更を見て、`CHANGELOG.md` の `## [x.y.z] - 未リリース` の節を埋めます。
   ```bash
   git log --oneline v0.5.0..origin/main   # 最初のリリースでは、0.4.1 以降（999e5d9..origin/main）
   ```
   使う人に関係のある変更を「追加／変更／修正／開発」に分けて、日本語で書きます。括弧内は Redmine の課題番号です。
2. **番号と日付を入れる**: `plugins/redmine_greenboard/init.rb` の `version` を新しい番号にし（次の版の準備として
   先に上げてあることもあります）、`CHANGELOG.md` の「未リリース」をリリースの日付（`YYYY-MM-DD`）にします。
3. **ビルドを確かめる**: `npm ci && ./src/build.sh` の後で `git status` に差分が無いこと（CI の「Build drift and lint」と同じです）。
4. **PR を作ってマージする**: 題名は「リリース x.y.z」。CI が通ってからマージします。
5. **タグを付ける**: main の、そのマージのコミットに付けます。
   ```bash
   git fetch origin
   git tag -a vx.y.z -m "Greenboard x.y.z" origin/main
   git push origin vx.y.z
   ```
6. **GitHub のリリース**: タグを push すると `.github/workflows/release.yml` が動きます。タグ・`init.rb`・CHANGELOG の
   番号がそろっていて、タグが main 上にあり、ビルド結果にずれが無いことを確かめてから、`greenboard-x.y.z.zip`（`themes/greenboard` と
   `plugins/redmine_greenboard` と `LICENSE`）を添付したリリースを作ります。本文は CHANGELOG のその版の節です。
   確認に失敗したときはリリースを作りません。タグを消して（`git push origin :refs/tags/vx.y.z`）、直してから付け直します。
7. リリースが済んだら、`CHANGELOG.md` の先頭に次の版の `## [x.y.z] - 未リリース` を足しておきます（任意）。

## 取得のしかた（使う人向け）

- リリースのページから `greenboard-x.y.z.zip` を落として展開し、`themes/greenboard` と `plugins/redmine_greenboard` を
  Redmine にコピーします。
- または `git clone --depth 1 --branch vx.y.z https://github.com/nerosui/greenboard-redmine-theme.git` で、その版を取得します。
