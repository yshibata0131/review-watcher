# PR レビュー監視の設定テンプレート。
# このファイルを config.sh にコピーし、環境に合わせて編集してください:
#   cp config.example.sh config.sh
# watch.sh / review-runner.sh から source されます。

# review_requested イベントのレビュアーが自分かを判定する GitHub ログイン名。
# gh CLI で認証しているアカウントと一致させること（`gh api user --jq .login` で確認）。
GH_LOGIN="your-github-username"

# Ghostty 内で起動するレビューコマンド（claude の初期プロンプト）。
# 使っているレビュー用スラッシュコマンドに置き換えてください。
# 例では最終レポートを日本語で出すよう指示を付与しています。
REVIEW_COMMAND=$'/review\n\n注意: 最終レポートは必ず日本語で記述すること。'

# レビューセッションで有効化するプラグイン（"plugin@marketplace" 形式）。
# REVIEW_COMMAND がプラグイン由来のコマンドの場合に指定します（未使用なら空配列）。
# worktree では project スコープのプラグイン設定が効かないため、ここで明示的に有効化する。
CLAUDE_ENABLED_PLUGINS=()

# レビューセッションの権限モード。
#   bypassPermissions … 全プロンプトをスキップ（確認ゼロ）。破壊的コマンドは guardrail.sh が
#                        PreToolUse フックでブロックするため、push/merge/rm 等は防げる。
#   default            … CLAUDE_ALLOWED_TOOLS で許可した操作はプロンプトなし、それ以外は都度確認
CLAUDE_PERMISSION_MODE="bypassPermissions"

# default モード時に事前許可するツール（プロンプトを出さない範囲）。
# レビューが使う read 系（サブエージェント起動＋git diff 解析）を網羅。
# 書き込み・破壊系（Edit/Write/rm/push 等）はここに無いので、出てきたら都度確認になる。
# 配列を空にすると全操作が都度確認になる。
CLAUDE_ALLOWED_TOOLS=(
  # サブエージェント起動（実ツール名は Agent。Task は別名互換のため両方）
  Agent Task
  Read Grep Glob TodoWrite WebFetch WebSearch NotebookRead
  # git（読み取り系サブコマンド）
  "Bash(git diff:*)" "Bash(git log:*)" "Bash(git show:*)" "Bash(git status:*)"
  "Bash(git rev-parse:*)" "Bash(git blame:*)" "Bash(git ls-files:*)" "Bash(git ls-tree:*)"
  "Bash(git branch:*)" "Bash(git merge-base:*)" "Bash(git rev-list:*)"
  "Bash(git for-each-ref:*)" "Bash(git cat-file:*)" "Bash(git describe:*)"
  "Bash(git tag:*)" "Bash(git remote:*)" "Bash(git config:*)" "Bash(git name-rev:*)"
  "Bash(git worktree list:*)" "Bash(git show-ref:*)" "Bash(git shortlog:*)"
  # gh（参照系）
  "Bash(gh pr:*)" "Bash(gh api:*)" "Bash(gh repo:*)" "Bash(gh issue:*)" "Bash(gh search:*)"
  # 一般的な読み取り・テキスト処理コマンド
  "Bash(rg:*)" "Bash(grep:*)" "Bash(ls:*)" "Bash(cat:*)" "Bash(find:*)"
  "Bash(head:*)" "Bash(tail:*)" "Bash(wc:*)" "Bash(sed:*)" "Bash(awk:*)"
  "Bash(sort:*)" "Bash(uniq:*)" "Bash(cut:*)" "Bash(tr:*)" "Bash(jq:*)"
  "Bash(echo:*)" "Bash(pwd)" "Bash(dirname:*)" "Bash(basename:*)" "Bash(realpath:*)"
  "Bash(file:*)" "Bash(tree:*)" "Bash(diff:*)" "Bash(comm:*)" "Bash(cd:*)"
)

# レビューに不要かつ破壊的な操作は禁止（deny は allow より優先）。
# 特に worktree の削除/追加はレビュー基盤を壊すため明示的にブロックする。
CLAUDE_DENIED_TOOLS=(
  "Bash(git worktree remove:*)" "Bash(git worktree add:*)" "Bash(git worktree move:*)"
  "Bash(git worktree prune:*)"
  "Bash(git push:*)" "Bash(git reset:*)" "Bash(git clean:*)" "Bash(rm:*)"
)

# レビュー専用クローン/ワークツリーのベースディレクトリ。
# 開発用の作業クローンとは完全に独立した場所。
#   $REVIEW_BASE/<owner>/<repo>/_base      … 専用クローン（.git 実体・1個）
#   $REVIEW_BASE/<owner>/<repo>/pr-<num>   … PR ごとの worktree（並行レビュー可）
REVIEW_BASE="$HOME/pr-reviews"

# state.tsv の保持日数（poll 末尾で自動 prune）。省略時 30。
# PRUNE_DAYS=30

# 古い pr-* worktree の保持日数（poll 末尾で自動 gc）。省略時 7。
# GC_DAYS=7
