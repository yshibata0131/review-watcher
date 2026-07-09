# review-watcher

自分に review-requested された GitHub PR をポーリングし、新規／再依頼を検知したら
新規ターミナルウィンドウで `claude` のレビューセッションを自動起動するツール。

レビューは PR ごとの専用 git worktree 上で走るため、開発中の作業ツリーを汚しません。
`bypassPermissions` で動かしつつ、破壊的コマンドは `guardrail.sh`（PreToolUse フック）で
ハードブロックします。

## 構成

| ファイル | 役割 |
|---------|------|
| `watch.sh` | エントリポイント。依頼中 PR をポーリングし、新規/再依頼をウィンドウで開く |
| `review-runner.sh` | ウィンドウ内で実行。専用クローン＋worktree を用意し `claude` を起動 |
| `guardrail.sh` | PreToolUse フック。push/merge/rm 等の破壊的コマンドをブロック |
| `config.example.sh` | 設定テンプレート（コピーして `config.sh` を作る） |
| `state.tsv` | 既読管理（自動生成・gitignore。内部 PR データを含む） |

## 前提

- macOS（`open` コマンドを使用）＋ [Ghostty](https://ghostty.org/)（他ターミナルは後述の通り差し替え）
- `zsh` / [`gh` CLI](https://cli.github.com/)（認証済み）/ `git` / [`claude`](https://claude.com/claude-code)（PATH に）

## セットアップ

```bash
git clone https://github.com/yshibata0131/review-watcher.git ~/.claude/pr-review-watcher
cd ~/.claude/pr-review-watcher
cp config.example.sh config.sh
# config.sh を編集: 最低でも GH_LOGIN と REVIEW_COMMAND を自分の環境に合わせる
```

`GH_LOGIN` は `gh` の認証アカウントと一致させること（`gh api user --jq .login` で確認）。

## 使い方

```bash
./watch.sh          # 1 回ポーリング（新規/再依頼を開く）
./watch.sh seed     # 現在の依頼を「既読」として記録（初回に実行推奨。ウィンドウは開かない）
./watch.sh open <owner/repo> <num>  # 指定 PR を手動で開く
./watch.sh prune [days]  # state.tsv から days 日より古い行を削除（既定 30）
./watch.sh gc [days]     # days 日より古い pr-* worktree を削除（既定 7、_base は温存）
./watch.sh clean         # 全 worktree を削除（進行中も強制削除。手動用）
```

`prune` / `gc` は `poll` の末尾でも自動実行されるため、通常は手動実行不要です。

### 定期実行

常駐させず、Claude Code の `/loop` や cron で 15 分おきに叩く運用を想定:

```
/loop 15m ~/.claude/pr-review-watcher/watch.sh
```

初回はまず `./watch.sh seed` で現在の依頼を既読化しておくと、既存依頼が一斉に開くのを防げます。

## 他ターミナル / 他 OS へ

新規ウィンドウの起動は `watch.sh` の `open_review()` 内 1 箇所だけです。環境に合わせて差し替えてください:

| 環境 | 例 |
|------|-----|
| macOS + iTerm2 | `open -na iTerm --args ...` |
| Linux + GNOME | `gnome-terminal -- zsh -lc "$RUNNER '$nwo' '$num'"` |
| tmux | `tmux new-window "zsh -lc \"$RUNNER '$nwo' '$num'\""` |
