#!/bin/zsh
# PreToolUse フック（Bash 用）。
# bypassPermissions では permissions.deny が無効化されるため、
# レビューに不要かつ破壊的なコマンドをここでハードブロックする。
#
# 仕組み: stdin に渡される JSON（tool_input.command を含む）を直接 grep し、
# 禁止パターンに一致したら exit 2 でツール実行をブロックする。
# Bash の tool_input は command フィールドのみなので raw grep で安全。

emulate -L zsh
input=$(cat)

# 禁止パターン（git -C <path> 形式も考慮）。
# 単語途中の誤マッチ（例: "legit "）を避けるため、追加分は先頭に区切り文字クラスを付ける。
# 注意: レビュー結果の投稿に使う gh pr comment / gh pr review / gh api の POST は
#       意図的にブロックしない（投稿経路を壊さないため）。
forbidden=(
  'worktree +(remove|add|move|prune)'   # worktree 破壊（レビュー基盤を壊す）
  'git +(-C +[^ ]+ +)?push'             # push（リモートへの書き込み）
  'git +(-C +[^ ]+ +)?reset'            # 履歴/作業ツリーの破壊
  'git +(-C +[^ ]+ +)?clean'            # 未追跡ファイル削除
  '(^|[[:space:];&|("])rm +'            # ファイル削除（JSON の開始クォート " も区切りに含む）
  # --- リモート不可逆操作（PR/リポジトリ）。参照系 view/list/diff/review/comment は許可のまま ---
  '(^|[[:space:];&|("])gh +pr +(merge|close|edit|ready|reopen|lock|unlock|delete)'
  '(^|[[:space:];&|("])gh +repo +(delete|archive|rename)'
  '(^|[[:space:];&|("])gh +release +(create|delete|edit|upload)'
  '(^|[[:space:];&|("])gh +workflow +run'
  '(^|[[:space:];&|("])gh +secret +'
  # --- ローカルの履歴/作業ツリー変更。diff/log/show/status 等の参照系は許可のまま ---
  '(^|[[:space:];&|("])git +(-C +[^ ]+ +)?(commit|checkout|switch|restore|merge|rebase|cherry-pick|revert|stash|am|apply)'
  '(^|[[:space:];&|("])git +(-C +[^ ]+ +)?branch +(-D|-d|-m|-M|--delete|--move)'   # branch 一覧は許可、削除/改名のみ禁止
  '(^|[[:space:];&|("])git +(-C +[^ ]+ +)?tag +(-d|--delete)'                       # tag 一覧は許可、削除のみ禁止
  '(^|[[:space:];&|("])mv +'             # ファイル移動
)

for pat in $forbidden; do
  if print -r -- "$input" | grep -qE "$pat"; then
    print -r -- "ガードレールによりブロック: レビューでは実行できないコマンドです（pattern: ${pat}）。読み取り専用の操作に限定してください。" >&2
    exit 2
  fi
done

exit 0
