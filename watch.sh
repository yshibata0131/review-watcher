#!/bin/zsh
# review-requested な PR を 1 回ポーリングし、新規/再依頼があれば
# Ghostty 新規ウィンドウでレビューを開く。
#
# 使い方:
#   watch.sh            … ポーリング（新規/再依頼を開く）
#   watch.sh poll       … 同上
#   watch.sh seed       … 現在の依頼を「既読」として記録（ウィンドウは開かない）
#   watch.sh open <owner/repo> <num> … 指定 PR を手動で開く（テスト用）
#   watch.sh clean      … レビュー用 worktree(pr-*) を全削除（進行中も強制削除。手動用）
#   watch.sh prune [days] … state.tsv から days 日より古い行を削除（既定 30。poll 末尾でも自動実行）
#   watch.sh gc [days]  … days 日より古い pr-* worktree だけ削除（既定 7。_base 温存。poll 末尾でも自動実行）

emulate -L zsh
set -u

SCRIPT_DIR="${0:A:h}"
source "$SCRIPT_DIR/config.sh"

STATE_FILE="$SCRIPT_DIR/state.tsv"   # "key<TAB>最新依頼時刻" の行を保持
RUNNER="$SCRIPT_DIR/review-runner.sh"
[[ -f "$STATE_FILE" ]] || : > "$STATE_FILE"

log() { print -r -- "[$(date '+%Y-%m-%d %H:%M:%S')] $*" }

# Ghostty 新規ウィンドウでレビューを開く（リポジトリ準備は review-runner 側）
open_review() {
  local nwo="$1" num="$2"
  log "open: ${nwo}#${num}"
  open -na Ghostty --args -e /bin/zsh -lc "$RUNNER '$nwo' '$num'"
}

# 自分への review_requested イベントの最新時刻を取得（ISO8601・無ければ空）
latest_request_time() {
  local nwo="$1" num="$2"
  gh api "repos/$nwo/issues/$num/timeline" --paginate \
    -H "Accept: application/vnd.github+json" \
    --jq ".[] | select(.event==\"review_requested\" and .requested_reviewer.login==\"$GH_LOGIN\") | .created_at" \
    2>/dev/null | sort | tail -n1
}

# 状態は TSV（key<TAB>timestamp）で保持。jq 非依存にするため awk を使う。
state_get() {
  awk -F'\t' -v k="$1" '$1==k {print $2; exit}' "$STATE_FILE"
}
state_set() {
  local tmp; tmp=$(mktemp)
  awk -F'\t' -v k="$1" '$1!=k' "$STATE_FILE" > "$tmp"
  printf '%s\t%s\n' "$1" "$2" >> "$tmp"
  mv "$tmp" "$STATE_FILE"
}

# review-requested な PR を "owner/repo<TAB>num" で返す。
# user-review-requested は個人宛依頼のみ（review-requested だと所属チーム宛も拾う）。
# draft は除外する。draft 中に個別指定されても ready for review になるまで検知せず、
# ready 後の初回ポーリングで state.tsv 未記録の新規として検知される。
list_requested_prs() {
  gh search prs --state=open --draft=false \
    --json number,repository \
    --jq '.[] | "\(.repository.nameWithOwner)\t\(.number)"' \
    -- "user-review-requested:@me" 2>/dev/null
}

# state.tsv から days 日より古いタイムスタンプの行を削除する。
# マージ/クローズ済み PR は再依頼が来ず ts が古くなるため自然に消える。
# 長期オープン PR が再依頼されても ts は必ず新しくなるため open 判定は壊れない。
# 引数: 保持日数（省略時 30）。ISO8601 UTC は辞書順比較で時系列順になる点を利用。
prune_state() {
  local days="${1:-30}"
  local cutoff
  # BSD date（macOS）→ 失敗したら GNU date（Linux）の順に試す
  cutoff=$(date -u -v-${days}d '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null) \
    || cutoff=$(date -u -d "${days} days ago" '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null)
  if [[ -z "$cutoff" ]]; then
    log "prune: cutoff 日時の計算に失敗（date 非対応）。スキップします"
    return 1
  fi
  local before after tmp
  before=$(wc -l < "$STATE_FILE" | tr -d ' ')
  tmp=$(mktemp)
  awk -F'\t' -v c="$cutoff" 'NF>=2 && $2 >= c' "$STATE_FILE" > "$tmp"
  mv "$tmp" "$STATE_FILE"
  after=$(wc -l < "$STATE_FILE" | tr -d ' ')
  if (( before > after )); then
    log "prune: ${before} → ${after} 行（${days}日より古い $(( before - after )) 行を削除）"
  fi
  return 0
}

# N 日より古い pr-* worktree を削除する（_base は残す）。
# 判定は worktree ディレクトリの mtime。進行中レビューは新しいため巻き込まれない。
# clean（全削除）と違い、閾値より古いものだけを対象にするため poll 末尾で自動実行しても安全。
# 引数: 保持日数（省略時 7）。
gc_worktrees() {
  local days="${1:-7}"
  local removed=0 wt base
  # (N/md+${days}) = nullglob・ディレクトリのみ・mtime が days 日より古い
  for wt in "$REVIEW_BASE"/*/*/pr-*(N/md+${days}); do
    base="${wt:h}/_base"
    log "gc: remove worktree (${days}d+): $wt"
    git -C "$base" worktree remove --force "$wt" 2>/dev/null || rm -rf "$wt"
    (( removed++ ))
  done
  if (( removed > 0 )); then
    log "gc: ${removed} 個の古い worktree を削除しました"
  fi
  return 0
}

cmd="${1:-poll}"

case "$cmd" in
  open)
    [[ $# -lt 3 ]] && { log "usage: watch.sh open <owner/repo> <num>"; exit 1 }
    open_review "$2" "$3"
    ;;

  clean)
    for wt in "$REVIEW_BASE"/*/*/pr-*(N/); do
      base="${wt:h}/_base"
      log "remove worktree: $wt"
      git -C "$base" worktree remove --force "$wt" 2>/dev/null || rm -rf "$wt"
    done
    log "クリーンアップ完了"
    ;;

  prune)
    prune_state "${2:-${PRUNE_DAYS:-30}}"
    ;;

  gc)
    gc_worktrees "${2:-${GC_DAYS:-7}}"
    ;;

  seed|poll)
    # prune が削除する古さの依頼は、記録しても即消えて毎回再オープンされる
    # （オープンなまま依頼だけ古い PR で無限ループ）ため、開く前に除外する。
    stale_cutoff=$(date -u -v-${PRUNE_DAYS:-30}d '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null) \
      || stale_cutoff=$(date -u -d "${PRUNE_DAYS:-30} days ago" '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null)
    prs=$(list_requested_prs)
    if [[ -z "$prs" ]]; then
      log "review-requested な PR はありません"
      if [[ "$cmd" == "poll" ]]; then
        prune_state "${PRUNE_DAYS:-30}"
        gc_worktrees "${GC_DAYS:-7}"
      fi
      exit 0
    fi
    opened=0
    while IFS=$'\t' read -r nwo num; do
      [[ -z "$nwo" ]] && continue
      latest=$(latest_request_time "$nwo" "$num")
      if [[ -z "$latest" ]]; then
        log "${nwo}#${num}: review_requested イベントが見つからずスキップ"
        continue
      fi
      key="${nwo}#${num}"
      if [[ -n "$stale_cutoff" && "$latest" < "$stale_cutoff" ]]; then
        log "${key}: 依頼が古い（${latest} < ${stale_cutoff}）ためスキップ"
        continue
      fi
      seen=$(state_get "$key")
      if [[ "$latest" == "$seen" ]]; then
        continue  # 変化なし → 対象外
      fi
      if [[ "$cmd" == "seed" ]]; then
        log "seed: ${key} を既読として記録"
        state_set "$key" "$latest"
      else
        if open_review "$nwo" "$num"; then
          state_set "$key" "$latest"
          (( opened++ ))
        fi
      fi
    done <<< "$prs"
    if [[ "$cmd" == "poll" ]]; then
      log "完了: ${opened} 件のレビューを開きました"
      prune_state "${PRUNE_DAYS:-30}"
      gc_worktrees "${GC_DAYS:-7}"
    fi
    ;;

  *)
    log "usage: watch.sh [poll|seed|open <owner/repo> <num>|clean|prune [days]|gc [days]]"
    exit 1
    ;;
esac
