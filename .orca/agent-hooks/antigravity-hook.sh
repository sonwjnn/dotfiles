#!/bin/sh
case "$ORCA_ANTIGRAVITY_EVENT" in
  Stop)
    printf '{"decision":""}\n'
    ;;
  PreToolUse)
    ;;
  *)
    printf "{}\n"
    ;;
esac
[ -n "${ORCA_PANE_KEY-}${ORCA_AGENT_PANE-}" ] || exit 0
payload=$(
  exec 2>/dev/null 3<&0
  orca_cat_bin=/bin/cat
  [ -x "$orca_cat_bin" ] || orca_cat_bin=$(command -p -v cat || command -v cat || printf cat)
  if [ -x /bin/sleep ]; then orca_sleep_bin=/bin/sleep; elif [ -x /usr/bin/sleep ]; then orca_sleep_bin=/usr/bin/sleep; else orca_sleep_bin=$(command -p -v sleep || command -v sleep || printf sleep); fi
  "$orca_cat_bin" <&3 3<&- &
  orca_cat_pid=$!
  (
    trap 'orca_sleep_pid=$!; [ -z "$orca_sleep_pid" ] || [ "$orca_sleep_pid" = "$orca_cat_pid" ] || kill "$orca_sleep_pid"; exit 0' TERM INT
    "$orca_sleep_bin" 3 </dev/null >/dev/null 3<&- &
    wait "$!" && kill "$orca_cat_pid"
  ) </dev/null >/dev/null 3<&- &
  orca_wd_pid=$!
  wait "$orca_cat_pid"
  kill "$orca_wd_pid"
  exec 3<&-
)
if [ -z "$payload" ]; then
  payload='{}'
fi
orca_hook_tool_event=
case "${ORCA_ANTIGRAVITY_EVENT:-}" in PreToolUse|PostToolUse|PostToolUseFailure|PostToolBatch) orca_hook_tool_event=1 ;; esac
orca_hook_cache_file() {
  orca_hook_cache_path=
  [ -r "${ORCA_AGENT_HOOK_ENDPOINT:-}" ] || return 1
  orca_hook_cache_id=$ORCA_PANE_KEY
  while :; do case "$orca_hook_cache_id" in *[/:]*) orca_hook_cache_id="${orca_hook_cache_id%%[/:]*}_${orca_hook_cache_id#*[/:]}" ;; *) break ;; esac; done
  orca_hook_cache_path="${ORCA_AGENT_HOOK_ENDPOINT%/*}/hook-metadata/pane-$orca_hook_cache_id"
}
orca_hook_cache_read() {
  orca_hook_cache_line= orca_hook_cache_agent=
  [ -r "$orca_hook_cache_path" ] || return 0
  { IFS= read -r orca_hook_cache_line; IFS= read -r orca_hook_cache_agent; } 2>/dev/null < "$orca_hook_cache_path"
}
orca_hook_cache_write() {
  [ -d "${1%/*}" ] || mkdir -m 700 "${1%/*}" 2>/dev/null || return 0
  umask 077
  printf '%s\n' "$2" ${3:+"$3"} 2>/dev/null > "$1.$$" && mv -f "$1.$$" "$1" 2>/dev/null || { true 2>/dev/null > "$1"; [ ! -e "$1.$$" ] || rm -f "$1.$$" 2>/dev/null; }
}
orca_hook_meta_curl_write() {
  [ -d "${1%/*}" ] || mkdir -m 700 "${1%/*}" 2>/dev/null || return 1
  umask 077
  printf 'header = "X-Orca-Agent-Hook-Meta: %s"\n' "$2" 2>/dev/null > "$1.curl.$$" && mv -f "$1.curl.$$" "$1.curl" 2>/dev/null || { rm -f "$1.curl" "$1.curl.$$" 2>/dev/null; return 1; }
}
orca_hook_pack_metadata() {
  orca_hook_meta_key="${#ORCA_PANE_KEY}:$ORCA_PANE_KEY ${#ORCA_TAB_ID}:$ORCA_TAB_ID ${#ORCA_AGENT_LAUNCH_TOKEN}:$ORCA_AGENT_LAUNCH_TOKEN ${#ORCA_WORKTREE_ID}:$ORCA_WORKTREE_ID ${#ORCA_AGENT_HOOK_ENV}:$ORCA_AGENT_HOOK_ENV ${#ORCA_AGENT_HOOK_VERSION}:$ORCA_AGENT_HOOK_VERSION"
  orca_hook_meta_file= orca_hook_meta_curl= orca_hook_cache_agent=
  if orca_hook_cache_file; then
    orca_hook_meta_file=$orca_hook_cache_path
    orca_hook_cache_read
    orca_hook_metadata=${orca_hook_cache_line%% *}
    if [ -n "$orca_hook_metadata" ] && [ "${orca_hook_cache_line#* }" = "$orca_hook_meta_key" ]; then
      orca_hook_meta_curl_line=
      [ ! -r "$orca_hook_meta_file.curl" ] || { IFS= read -r orca_hook_meta_curl_line; } 2>/dev/null < "$orca_hook_meta_file.curl"
      if [ "$orca_hook_meta_curl_line" = "header = \"X-Orca-Agent-Hook-Meta: $orca_hook_metadata\"" ] || orca_hook_meta_curl_write "$orca_hook_meta_file" "$orca_hook_metadata"; then
        orca_hook_meta_curl="$orca_hook_meta_file.curl"
      fi
      return 0
    fi
  fi
  orca_hook_metadata=$(printf '%s\037%s\037%s\037%s\037%s\037%s' "$ORCA_PANE_KEY" "$ORCA_TAB_ID" "$ORCA_AGENT_LAUNCH_TOKEN" "$ORCA_WORKTREE_ID" "$ORCA_AGENT_HOOK_ENV" "$ORCA_AGENT_HOOK_VERSION" | base64 | tr -d '\n') && [ -n "$orca_hook_metadata" ] || return 1
  if [ -n "$orca_hook_meta_file" ]; then
    if orca_hook_meta_curl_write "$orca_hook_meta_file" "$orca_hook_metadata"; then
      orca_hook_meta_curl="$orca_hook_meta_file.curl"
    fi
    orca_hook_cache_write "$orca_hook_meta_file" "$orca_hook_metadata $orca_hook_meta_key" "$orca_hook_cache_agent"
  fi
  return 0
}
orca_agent_process= orca_agent_pid="${ORCA_HOOK_AGENT_PID:-}"
orca_agent_stat_fields() { orca_agent_ppid=${2-}; orca_agent_start=${20-}; }
[ -z "${ORCA_PANE_KEY:-}" ] || case "$orca_agent_pid" in ""|*[!0-9]*) ;; *)
  if [ -r "/proc/$orca_agent_pid/stat" ]; then
    orca_agent_stat= orca_agent_line= orca_agent_boot= orca_agent_start= orca_agent_ppid= orca_agent_cmdline=
    while IFS= read -r orca_agent_line || [ -n "$orca_agent_line" ]; do orca_agent_stat="$orca_agent_stat$orca_agent_line "; orca_agent_line=; done 2>/dev/null < "/proc/$orca_agent_pid/stat"
    orca_agent_stat_fields ${orca_agent_stat##*) }
    case "${orca_agent_stat%%) *}" in *" (sh"|*" (dash"|*" (bash"|*" (zsh")
      while IFS= read -r orca_agent_line || [ -n "$orca_agent_line" ]; do orca_agent_cmdline="$orca_agent_cmdline$orca_agent_line "; orca_agent_line=; done 2>/dev/null < "/proc/$orca_agent_pid/cmdline"
      case "$orca_agent_cmdline" in *ORCA_HOOK_AGENT_PID=*)
        case "$orca_agent_ppid" in ""|0|1|*[!0-9]*) ;; *)
          if [ -r "/proc/$orca_agent_ppid/stat" ]; then
            orca_agent_pid=$orca_agent_ppid orca_agent_stat= orca_agent_line= orca_agent_start=
            while IFS= read -r orca_agent_line || [ -n "$orca_agent_line" ]; do orca_agent_stat="$orca_agent_stat$orca_agent_line "; orca_agent_line=; done 2>/dev/null < "/proc/$orca_agent_pid/stat"
            orca_agent_stat_fields ${orca_agent_stat##*) }
          fi ;; esac ;; esac ;; esac
    IFS= read -r orca_agent_boot 2>/dev/null < /proc/sys/kernel/random/boot_id
    orca_agent_ns= orca_agent_kthreadd= orca_agent_self=
    IFS= read -r orca_agent_kthreadd 2>/dev/null < /proc/2/comm
    IFS=" " read -r orca_agent_self orca_agent_line 2>/dev/null < /proc/self/stat
    [ "$orca_agent_kthreadd $orca_agent_self" = "kthreadd $$" ] || orca_agent_ns=$(readlink /proc/self/ns/pid 2>/dev/null)
    case "$orca_agent_ns" in "pid:["*"]") orca_agent_ns=",\"pidNamespace\":\"$orca_agent_ns\"" ;; *) orca_agent_ns= ;; esac
    case "$orca_agent_start" in ""|*[!0-9]*) ;; *)
      [ -z "$orca_agent_boot" ] || orca_agent_process="{\"pid\":$orca_agent_pid,\"platform\":\"linux\",\"startTime\":\"$orca_agent_boot:$orca_agent_start\"$orca_agent_ns}" ;; esac
  elif case "${OSTYPE-}" in darwin*) ;; *) [ "$(uname -s 2>/dev/null)" = Darwin ] ;; esac; then
    orca_agent_cache= orca_agent_cached= orca_agent_header= orca_agent_key="$orca_agent_pid ${#ORCA_AGENT_LAUNCH_TOKEN}:${ORCA_AGENT_LAUNCH_TOKEN:-}"
    if orca_hook_cache_file; then
      orca_agent_cache=$orca_hook_cache_path
      orca_hook_cache_read
      orca_agent_header=$orca_hook_cache_line orca_agent_cached=$orca_hook_cache_agent
    fi
    case "${orca_hook_tool_event:-}:$orca_agent_cached" in "1:$orca_agent_key {\"pid\":$orca_agent_pid,\"platform\":\"darwin\",\"startTime\":\""?*'"}') orca_agent_process=${orca_agent_cached#"$orca_agent_key "} ;; esac
    if [ -z "$orca_agent_process" ]; then
      orca_agent_cmdline=$(exec /bin/ps -p "$orca_agent_pid" -o ppid=,args= 2>/dev/null)
      orca_agent_cmdline=${orca_agent_cmdline#"${orca_agent_cmdline%%[! ]*}"}
      orca_agent_ppid=${orca_agent_cmdline%% *}
      orca_agent_cmdline=${orca_agent_cmdline#* }
      orca_agent_cmdline=${orca_agent_cmdline#"${orca_agent_cmdline%%[! ]*}"}
      case "${orca_agent_cmdline%% *}" in sh|*/sh|dash|*/dash|bash|*/bash|zsh|*/zsh)
        case "$orca_agent_cmdline" in *ORCA_HOOK_AGENT_PID=*)
          case "$orca_agent_ppid" in ""|0|1|*[!0-9]*) ;; *) orca_agent_pid=$orca_agent_ppid ;; esac ;; esac ;; esac
      orca_agent_start=$(TZ=UTC0 LC_ALL=C exec /bin/ps -p "$orca_agent_pid" -o lstart= 2>/dev/null)
      orca_agent_start=${orca_agent_start#"${orca_agent_start%%[! ]*}"}
      orca_agent_start=${orca_agent_start%"${orca_agent_start##*[! ]}"}
      [ -z "$orca_agent_start" ] || orca_agent_process="{\"pid\":$orca_agent_pid,\"platform\":\"darwin\",\"startTime\":\"$orca_agent_start\"}"
      orca_agent_owner=${orca_agent_cached%% *}
      case "$orca_agent_owner" in ""|*[!0-9]*|"$orca_agent_pid") ;; *) ! kill -0 "$orca_agent_owner" 2>/dev/null || orca_agent_cache= ;; esac
      orca_agent_record=${orca_agent_process:+"$orca_agent_key $orca_agent_process"}
      [ -z "$orca_agent_cache" ] || { [ ! -f "$orca_agent_cache" ] && [ -z "$orca_agent_record" ]; } || [ "$orca_agent_pid" != "${ORCA_HOOK_AGENT_PID:-}" ] || [ "$orca_agent_cached" = "$orca_agent_record" ] || orca_hook_cache_write "$orca_agent_cache" "$orca_agent_header" "$orca_agent_record"
    fi
  fi ;;
esac
orca_tmux_pane=
case "${TMUX_PANE:-}" in %[0-9]*) [ -z "${TMUX:-}" ] || orca_tmux_pane="$TMUX_PANE ${TMUX%,*,*}" ;; esac
[ "$orca_tmux_pane" != "${ORCA_INHERITED_TMUX:-}" ] || orca_tmux_pane=
spool_hook_event() {
  case "${ORCA_ANTIGRAVITY_EVENT:-}" in PreToolUse|PostToolUse|PostToolUseFailure|PostToolBatch) return 0 ;; esac
  [ -n "${ORCA_AGENT_HOOK_ENDPOINT:-}" ] || return 0
  [ -n "${ORCA_PANE_KEY:-}" ] || return 0
  [ -r "$ORCA_AGENT_HOOK_ENDPOINT" ] || return 0
  spool_base=${ORCA_AGENT_HOOK_ENDPOINT%/*}
  spool_dir="$spool_base/spool"
  mkdir -p "$spool_dir" 2>/dev/null || return 0
  chmod 700 "$spool_dir" 2>/dev/null || :
  spool_id=$(printf %s "${ORCA_PANE_KEY:-unknown}" | tail -c 36 | tr '/:' '__')
  spool_file="$spool_dir/pane-$spool_id.jsonl"
  if [ -f "$spool_file" ] && find "$spool_file" -mtime +7 -print -quit 2>/dev/null | grep -q .; then : > "$spool_file"; fi
  [ -f "$spool_file" ] || : > "$spool_file"
  spool_size=$(wc -c < "$spool_file" 2>/dev/null || printf 0)
  [ "$spool_size" -lt 5242880 ] || return 0
  spool_now=$(date +%s%3N 2>/dev/null || printf '')
  case "$spool_now" in ''|*[!0-9]*) spool_now=$(date +%s 2>/dev/null || printf 0); spool_now=$((spool_now * 1000)) ;; esac
  spool_json_escape() { case "$1" in *[!A-Za-z0-9._:/-]*) printf %s "$1" | LC_ALL=C tr '\n' ' ' | LC_ALL=C sed 's/\\/\\\\/g; s/"/\\"/g; s/[[:cntrl:]]/ /g' ;; *) printf %s "$1" ;; esac; }
  case "$payload" in *'
'*) spool_payload=$(printf %s "$payload" | LC_ALL=C tr '\n' ' ') ;; *) spool_payload=$payload ;; esac
  { printf '\n{"hookEventName":"%s","paneKey":"%s","tabId":"%s","worktreeId":"%s","env":"%s","version":"%s","launchToken":"%s","source":"%s","receivedAt":%s,"agentProcess":"%s","tmuxPane":"%s","payload":%s}\n' "$(spool_json_escape "${ORCA_ANTIGRAVITY_EVENT:-}")" "$(spool_json_escape "${ORCA_PANE_KEY:-}")" "$(spool_json_escape "${ORCA_TAB_ID:-}")" "$(spool_json_escape "${ORCA_WORKTREE_ID:-}")" "$(spool_json_escape "${ORCA_AGENT_HOOK_ENV:-}")" "$(spool_json_escape "${ORCA_AGENT_HOOK_VERSION:-}")" "$(spool_json_escape "${ORCA_AGENT_LAUNCH_TOKEN:-}")" "$(spool_json_escape "antigravity")" "$spool_now" "$(spool_json_escape "${orca_agent_process:-}")" "$(spool_json_escape "${orca_tmux_pane:-}")" "$spool_payload"; } >> "$spool_file" 2>/dev/null || :
  chmod 600 "$spool_file" 2>/dev/null || :
}
if [ -n "$ORCA_AGENT_HOOK_ENDPOINT" ] && [ -r "$ORCA_AGENT_HOOK_ENDPOINT" ]; then
  . "$ORCA_AGENT_HOOK_ENDPOINT" 2>/dev/null || :
fi
if [ -z "$ORCA_AGENT_HOOK_PORT" ] || [ -z "$ORCA_AGENT_HOOK_TOKEN" ] || [ -z "$ORCA_PANE_KEY" ]; then
  spool_hook_event
  exit 0
fi
{
  orca_hook_token_cfg=
  case "${ORCA_AGENT_HOOK_ENDPOINT:-}" in (*/*)
    orca_hook_token_cfg_cand="${ORCA_AGENT_HOOK_ENDPOINT%/*}/endpoint.curl"
    orca_hook_token_cfg_line=
    [ ! -r "$orca_hook_token_cfg_cand" ] || { IFS= read -r orca_hook_token_cfg_line; } 2>/dev/null < "$orca_hook_token_cfg_cand"
    [ "$orca_hook_token_cfg_line" != "header = \"X-Orca-Agent-Hook-Token: $ORCA_AGENT_HOOK_TOKEN\"" ] || orca_hook_token_cfg="$orca_hook_token_cfg_cand"
  ;; esac
  if [ -n "$orca_hook_token_cfg" ] && [ -z "${ORCA_AGENT_LAUNCH_TOKEN:-}" ]; then
    printf '%s' "$payload" | LC_ALL= LC_NUMERIC=C curl -sS -X POST "http://127.0.0.1:${ORCA_AGENT_HOOK_PORT}/hook/antigravity" \
      --connect-timeout 0.5 --max-time 1.5 \
      --noproxy "127.0.0.1" \
      -K "$orca_hook_token_cfg" \
      --data-urlencode "launchToken=" \
      -H "Content-Type: application/x-www-form-urlencoded" \
      --data-urlencode "paneKey=${ORCA_PANE_KEY}" \
      --data-urlencode "tabId=${ORCA_TAB_ID}" \
      --data-urlencode "worktreeId=${ORCA_WORKTREE_ID}" \
      --data-urlencode "env=${ORCA_AGENT_HOOK_ENV}" \
      --data-urlencode "version=${ORCA_AGENT_HOOK_VERSION}" \
      --data-urlencode "hook_event_name=${ORCA_ANTIGRAVITY_EVENT}" \
      --data-urlencode "agentProcess=${orca_agent_process}" \
      --data-urlencode "tmuxPane=${orca_tmux_pane}" \
      --data-urlencode "payload@-"
  else
    orca_curl_fd=/dev/fd/3; [ -d /dev/fd ] || orca_curl_fd=/proc/self/fd/3
    orca_curl_tok="$ORCA_AGENT_HOOK_TOKEN"
    case "$orca_curl_tok" in (*[!A-Za-z0-9._:/-]*) orca_curl_tok=$(printf '%s' "$orca_curl_tok" | LC_ALL=C tr '\r\n' '  ' | LC_ALL=C sed 's/\\/\\\\/g; s/"/\\"/g') ;; esac
    orca_curl_launch="${ORCA_AGENT_LAUNCH_TOKEN:-}"
    case "$orca_curl_launch" in (*[!A-Za-z0-9._:/-]*) orca_curl_launch=$(printf '%s' "$orca_curl_launch" | LC_ALL=C tr '\r\n' '  ' | LC_ALL=C sed 's/\\/\\\\/g; s/"/\\"/g') ;; esac
    printf 'header = "X-Orca-Agent-Hook-Token: %s"\ndata-urlencode = "launchToken=%s"\n' "$orca_curl_tok" "$orca_curl_launch" | { printf '%s' "$payload" | LC_ALL= LC_NUMERIC=C curl -sS -X POST "http://127.0.0.1:${ORCA_AGENT_HOOK_PORT}/hook/antigravity" \
      --connect-timeout 0.5 --max-time 1.5 \
      --noproxy "127.0.0.1" \
      -K "$orca_curl_fd" \
      -H "Content-Type: application/x-www-form-urlencoded" \
      --data-urlencode "paneKey=${ORCA_PANE_KEY}" \
      --data-urlencode "tabId=${ORCA_TAB_ID}" \
      --data-urlencode "worktreeId=${ORCA_WORKTREE_ID}" \
      --data-urlencode "env=${ORCA_AGENT_HOOK_ENV}" \
      --data-urlencode "version=${ORCA_AGENT_HOOK_VERSION}" \
      --data-urlencode "hook_event_name=${ORCA_ANTIGRAVITY_EVENT}" \
      --data-urlencode "agentProcess=${orca_agent_process}" \
      --data-urlencode "tmuxPane=${orca_tmux_pane}" \
      --data-urlencode "payload@-"; } 3<&0
  fi
} >/dev/null 2>&1 || spool_hook_event
exit 0
