#!/bin/zsh
# Ghostty 新規ウィンドウ内で実行される。
# 専用クローン＋PR ごとの worktree を用意し、claude でレビューを起動する。
# 引数: <owner/repo> <pr-number>

emulate -L zsh
source "${0:A:h}/config.sh"

nwo="$1"; num="$2"
base="$REVIEW_BASE/$nwo/_base"
wt="$REVIEW_BASE/$nwo/pr-$num"

print -P "%F{cyan}========================================%f"
print -P "%F{cyan} PR Review: ${nwo}#${num}%f"
title=$(gh pr view "$num" --repo "$nwo" --json title --jq .title 2>/dev/null)
[[ -n "$title" ]] && print -P "%F{cyan} ${title}%f"
print -P "%F{cyan}========================================%f"
print ""

# 専用クローン（_base）が無ければ作成
if [[ ! -d "$base/.git" ]]; then
  print "専用クローンを作成中: $base"
  mkdir -p "${base:h}"
  if ! gh repo clone "$nwo" "$base"; then
    print "クローンに失敗しました"; exec /bin/zsh -l
  fi
fi

# PR の先端を fetch（fork PR も pull/<num>/head で取得できる）
print "PR #${num} を取得中..."
git -C "$base" worktree prune  # 孤立した worktree 管理情報を掃除

# 「ディレクトリ存在」ではなく「有効な worktree か」で判定する。
# （レビュー中に worktree が削除され .git の無い残骸が残るケースがあるため）
if [[ -e "$wt/.git" ]] && git -C "$base" worktree list --porcelain | grep -qx "worktree $wt"; then
  # 有効な既存 worktree（再依頼）を最新へ更新
  if ! git -C "$wt" fetch origin "pull/$num/head" --force; then
    print "fetch に失敗しました"; exec /bin/zsh -l
  fi
  git -C "$wt" checkout --detach --force FETCH_HEAD
else
  # 壊れた/孤立した残骸を除去してから作り直す
  if [[ -e "$wt" ]]; then
    git -C "$base" worktree remove --force "$wt" 2>/dev/null
    rm -rf "$wt"
  fi
  if ! git -C "$base" fetch origin "pull/$num/head" --force; then
    print "fetch に失敗しました"; exec /bin/zsh -l
  fi
  git -C "$base" worktree add --force --detach "$wt" FETCH_HEAD
fi

if ! cd "$wt"; then
  print "worktree への移動に失敗しました: $wt"; exec /bin/zsh -l
fi

print ""
# 権限モード + 事前許可ツール（permissions.allow）を組み立てて起動。
# allow ルールは内部スペースを含む（例: Bash(git diff:*)）ため、
# --allowedTools ではなく --settings に JSON で渡す。
claude_args=(--permission-mode "${CLAUDE_PERMISSION_MODE:-default}")
# settings JSON を手組み（jq 非依存）。ルールに " や \ を含めないこと。
json_array() {
  local out=() t
  for t in "$@"; do out+=("\"$t\""); done
  print -r -- "${(j:,:)out}"
}

# permissions（default モード時に有効。bypass では無視されるが付けておいて害はない）
perm_sub=()
(( ${#CLAUDE_ALLOWED_TOOLS[@]} )) && perm_sub+=("\"allow\":[$(json_array "${CLAUDE_ALLOWED_TOOLS[@]}")]")
(( ${#CLAUDE_DENIED_TOOLS[@]} ))  && perm_sub+=("\"deny\":[$(json_array "${CLAUDE_DENIED_TOOLS[@]}")]")

# 破壊的コマンドをブロックする PreToolUse フック（bypass でも効く保険）
GUARDRAIL="${0:A:h}/guardrail.sh"

setting_fields=()
(( ${#perm_sub[@]} )) && setting_fields+=("\"permissions\":{${(j:,:)perm_sub}}")
if [[ -x "$GUARDRAIL" ]]; then
  setting_fields+=("\"hooks\":{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"command\",\"command\":\"$GUARDRAIL\"}]}]}")
fi
# プラグイン有効化（worktree では project スコープ設定が効かないため明示）
if (( ${#CLAUDE_ENABLED_PLUGINS[@]} )); then
  plugin_pairs=()
  for p in "${CLAUDE_ENABLED_PLUGINS[@]}"; do plugin_pairs+=("\"$p\":true"); done
  setting_fields+=("\"enabledPlugins\":{${(j:,:)plugin_pairs}}")
fi
if (( ${#setting_fields[@]} )); then
  settings_json="{${(j:,:)setting_fields}}"
  claude_args+=(--settings "$settings_json")
fi
claude "${claude_args[@]}" "${REVIEW_COMMAND:-/backend:review}"

# レビュー終了後もウィンドウを残し、追加作業できるようにする
exec /bin/zsh -l
