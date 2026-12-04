# FernwehTrigger

日本語 | [English](README.en.md)

GitHub の cron が動かないときに、[Fernweh](https://github.com/ubiquitous-o/Fernweh) と [FernwehFrame](https://github.com/ubiquitous-o/FernwehFrame) の動画リストを新しく保つためのスクリプトです。

どちらのプロジェクトも、GitHub Actions のワークフロー（`fetch-videos.yml`）が `schedule` トリガーで2時間ごとに `videos.json` を更新する作りです。ところが 2026-08-27 から、GitHub はこの定期実行をごく一部しか作らなくなりました。作られても何時間も遅れ、まったく作られない日もあります（[community discussion #207346](https://github.com/orgs/community/discussions/207346)）。同じワークフローを手動で起動する（`workflow_dispatch`）ほうは、毎回すぐ動きます。

`trigger.sh` は常時ついている機械（額縁の中の Mac）で動き、その手動起動を代わりにやります。ただし必要なときだけです。

- 15分ごとに、ワークフローが直近150分のあいだに動いたかを GitHub に聞く（定期実行でも手動でも、どちらでもよい）
- 動いていれば、何もしない
- 動いていなければ、`workflow_dispatch` で起動する

各リポジトリの cron はそのまま残します。GitHub の定期実行が復活すれば、このスクリプトは見るだけで何も起動しなくなるので、元に戻す作業はいりません。

## 必要なもの

- macOS（標準で入っている bash 3.2 と `curl` だけで動く）または Linux。`gh`・`jq`・Python はいりません
- GitHub の fine-grained personal access token

## 導入

1. このリポジトリをホームフォルダの下に clone します。macOS では `~/Documents` と `~/Desktop` の下は避けてください。裏で動くジョブはそこを読めません。

   ```bash
   git clone https://github.com/ubiquitous-o/FernwehTrigger.git ~/fernwehtrigger
   ```

2. GitHub でトークンを作ります。Settings → Developer settings → Personal access tokens → Fine-grained tokens。
   - Repository access: `Fernweh` と `FernwehFrame` だけ
   - Permissions: Actions → Read and write（ほかは不要）

3. トークンを、自分だけが読めるファイルに入れます。

   ```bash
   mkdir -p ~/.config/fernweh-trigger && chmod 700 ~/.config/fernweh-trigger
   ```

   ```bash
   pbpaste > ~/.config/fernweh-trigger/token && chmod 600 ~/.config/fernweh-trigger/token
   ```

   （`pbpaste` は直前にコピーした内容を書き出します。Linux ではエディタでファイルに貼り付けてください。）

4. 何も起動せずに試します。

   ```bash
   ~/fernwehtrigger/trigger.sh --dry-run
   ```

5. 15分ごとのジョブを登録します。

   ```bash
   ~/fernwehtrigger/install.sh
   ```

   macOS では、ログイン中のユーザーの LaunchAgent（`com.fernweh.trigger`）として登録されます。Linux では、`crontab -e` で足す1行が表示されます。

## 動いているかの確認

```bash
~/fernwehtrigger/trigger.sh --status
```

リポジトリごとに、直近24時間の実行回数と、そのうち GitHub の定期実行が起動した回数を表示します。cron が健康なら12回くらいです。この数字が0に近いあいだは、このスクリプトが代わりに働いています。

ログは `~/Library/Logs/fernweh-trigger.log` です（長くなると自分で切り詰めます）。チェックのたびに、リポジトリごとに1行書きます。

| 行 | 意味 |
|----|------|
| `fresh (...), skip` | 直近150分に実行がある。何もしない |
| `stale, dispatched fetch-videos.yml (schedule runs in last 24h: N)` | 直近の実行がないので起動した。`N` で cron が復活したかが分かる |
| `dispatch FAILED: HTTP 401 ...` | トークンの期限切れか間違い。作り直してファイルを差し替える |
| `dispatch FAILED: HTTP 403 / 404 ...` | トークンに `Actions: Read and write` がない、またはそのリポジトリが対象に入っていない |
| `read failed: ...` | GitHub につながらなかった。何も起動せず、次のチェックでやり直す |

## 設定

環境変数で変えられます（どれも省略可）。LaunchAgent で動かす場合は、`trigger.sh` の先頭にある既定値を書き換えてください（launchd はシェルの設定ファイルを読みません）。

| 変数 | 既定値 | |
|------|--------|---|
| `FERNWEH_REPOS` | `ubiquitous-o/FernwehFrame ubiquitous-o/Fernweh` | 対象リポジトリ（空白区切り） |
| `FERNWEH_WORKFLOW` | `fetch-videos.yml` | ワークフローのファイル名 |
| `FERNWEH_REF` | `main` | ワークフローを動かすブランチ |
| `FERNWEH_STALE_MIN` | `150` | これより新しい実行がなければ起動する。cron の120分より長くして、cron が動くなら先に動けるようにしている |
| `FERNWEH_TOKEN_FILE` | `~/.config/fernweh-trigger/token` | トークンのファイル（`GITHUB_TOKEN` を設定してもよい） |
| `FERNWEH_LOG_FILE` | `~/Library/Logs/fernweh-trigger.log` | ログのファイル |
| `FERNWEH_INTERVAL_SEC` | `900` | `install.sh` が読む。チェックの間隔（秒） |

cron が止まっているあいだ、動画リストは150〜165分おき（1日9回くらい）に更新されます。もっと増やすなら `FERNWEH_STALE_MIN` を下げてください。

## 更新と削除

```bash
git -C ~/fernwehtrigger pull
```

```bash
~/fernwehtrigger/uninstall.sh
```

`uninstall.sh` は LaunchAgent を外します。トークンとログは残します。
