#!/bin/sh
if [ -n "$ORCA_CURSOR_HOOK_RESPONSE" ]; then
  printf '%s\n' "$ORCA_CURSOR_HOOK_RESPONSE"
else
  printf "{}\n"
fi
[ -n "${ORCA_PANE_KEY-}${ORCA_AGENT_PANE-}" ] || exit 0
payload=$({ command -p cat 2>/dev/null || cat; })
if [ -z "$payload" ]; then
  exit 0
fi
if [ -n "$GROK_HOOK_EVENT" ]; then
  exit 0
fi
spool_hook_event() {
  case "$payload" in *'"PreToolUse"'*|*'"PostToolUse"'*|*'"PostToolUseFailure"'*|*'"hook_event_name":"PostToolBatch"'*|*'"hook_event_name": "PostToolBatch"'*|*'"hook_event_name":"BeforeTool"'*|*'"hook_event_name":"AfterTool"'*) return 0 ;; esac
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
  { printf '\n{"paneKey":"%s","tabId":"%s","worktreeId":"%s","env":"%s","version":"%s","launchToken":"%s","source":"%s","receivedAt":%s,"agentProcess":"%s","tmuxPane":"%s","payload":%s}\n' "$(spool_json_escape "${ORCA_PANE_KEY:-}")" "$(spool_json_escape "${ORCA_TAB_ID:-}")" "$(spool_json_escape "${ORCA_WORKTREE_ID:-}")" "$(spool_json_escape "${ORCA_AGENT_HOOK_ENV:-}")" "$(spool_json_escape "${ORCA_AGENT_HOOK_VERSION:-}")" "$(spool_json_escape "${ORCA_AGENT_LAUNCH_TOKEN:-}")" "$(spool_json_escape "cursor")" "$spool_now" "$(spool_json_escape "${orca_agent_process:-}")" "$(spool_json_escape "${orca_tmux_pane:-}")" "$spool_payload"; } >> "$spool_file" 2>/dev/null || :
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
    printf '%s' "$payload" | LC_ALL= LC_NUMERIC=C curl -sS -X POST "http://127.0.0.1:${ORCA_AGENT_HOOK_PORT}/hook/cursor" \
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
      --data-urlencode "payload@-"
  else
    orca_curl_fd=/dev/fd/3; [ -d /dev/fd ] || orca_curl_fd=/proc/self/fd/3
    orca_curl_tok="$ORCA_AGENT_HOOK_TOKEN"
    case "$orca_curl_tok" in (*[!A-Za-z0-9._:/-]*) orca_curl_tok=$(printf '%s' "$orca_curl_tok" | LC_ALL=C tr '\r\n' '  ' | LC_ALL=C sed 's/\\/\\\\/g; s/"/\\"/g') ;; esac
    orca_curl_launch="${ORCA_AGENT_LAUNCH_TOKEN:-}"
    case "$orca_curl_launch" in (*[!A-Za-z0-9._:/-]*) orca_curl_launch=$(printf '%s' "$orca_curl_launch" | LC_ALL=C tr '\r\n' '  ' | LC_ALL=C sed 's/\\/\\\\/g; s/"/\\"/g') ;; esac
    printf 'header = "X-Orca-Agent-Hook-Token: %s"\ndata-urlencode = "launchToken=%s"\n' "$orca_curl_tok" "$orca_curl_launch" | { printf '%s' "$payload" | LC_ALL= LC_NUMERIC=C curl -sS -X POST "http://127.0.0.1:${ORCA_AGENT_HOOK_PORT}/hook/cursor" \
      --connect-timeout 0.5 --max-time 1.5 \
      --noproxy "127.0.0.1" \
      -K "$orca_curl_fd" \
      -H "Content-Type: application/x-www-form-urlencoded" \
      --data-urlencode "paneKey=${ORCA_PANE_KEY}" \
      --data-urlencode "tabId=${ORCA_TAB_ID}" \
      --data-urlencode "worktreeId=${ORCA_WORKTREE_ID}" \
      --data-urlencode "env=${ORCA_AGENT_HOOK_ENV}" \
      --data-urlencode "version=${ORCA_AGENT_HOOK_VERSION}" \
      --data-urlencode "payload@-"; } 3<&0
  fi
} >/dev/null 2>&1 || spool_hook_event
exit 0
