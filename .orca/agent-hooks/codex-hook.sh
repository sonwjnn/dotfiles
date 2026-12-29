#!/bin/sh
payload=$(if [ -x /bin/cat ]; then exec /bin/cat 2>/dev/null; fi; { command -p cat 2>/dev/null || cat; })
if [ -z "$payload" ]; then
  exit 0
fi
orca_tmux_pane=
case "${TMUX_PANE:-}" in %[0-9]*) [ -z "${TMUX:-}" ] || orca_tmux_pane="$TMUX_PANE ${TMUX%,*,*}" ;; esac
[ "$orca_tmux_pane" != "${ORCA_INHERITED_TMUX:-}" ] || orca_tmux_pane=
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
  { printf '\n{"paneKey":"%s","tabId":"%s","worktreeId":"%s","env":"%s","version":"%s","launchToken":"%s","source":"%s","receivedAt":%s,"agentProcess":"%s","tmuxPane":"%s","payload":%s}\n' "$(spool_json_escape "${ORCA_PANE_KEY:-}")" "$(spool_json_escape "${ORCA_TAB_ID:-}")" "$(spool_json_escape "${ORCA_WORKTREE_ID:-}")" "$(spool_json_escape "${ORCA_AGENT_HOOK_ENV:-}")" "$(spool_json_escape "${ORCA_AGENT_HOOK_VERSION:-}")" "$(spool_json_escape "${ORCA_AGENT_LAUNCH_TOKEN:-}")" "$(spool_json_escape "codex")" "$spool_now" "$(spool_json_escape "${orca_agent_process:-}")" "$(spool_json_escape "${orca_tmux_pane:-}")" "$spool_payload"; } >> "$spool_file" 2>/dev/null || :
  chmod 600 "$spool_file" 2>/dev/null || :
}
if [ -n "$CLAUDE_JOB_DIR$CODEBUDDY_JOB_DIR" ] || [ "$CODEBUDDY_SESSION_KIND" = bg ]; then
  exit 0
fi
[ -z "$CODEX_THREAD_ID" ] || exit 0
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
load_hook_endpoint() {
  endpoint_path="$1"
  unset ORCA_AGENT_HOOK_TRANSPORT
  case "$endpoint_path" in
    *.cmd)
      endpoint_cr=$(printf "\r")
      while IFS= read -r endpoint_line || [ -n "$endpoint_line" ]; do
        endpoint_line=${endpoint_line%"$endpoint_cr"}
        case "$endpoint_line" in
          "set ORCA_AGENT_HOOK_PORT="*) ORCA_AGENT_HOOK_PORT=${endpoint_line#*=} ;;
          "set ORCA_AGENT_HOOK_TOKEN="*) ORCA_AGENT_HOOK_TOKEN=${endpoint_line#*=} ;;
          "set ORCA_AGENT_HOOK_ENV="*) ORCA_AGENT_HOOK_ENV=${endpoint_line#*=} ;;
          "set ORCA_AGENT_HOOK_VERSION="*) ORCA_AGENT_HOOK_VERSION=${endpoint_line#*=} ;;
          "set ORCA_AGENT_HOOK_TRANSPORT="*) ORCA_AGENT_HOOK_TRANSPORT=${endpoint_line#*=} ;;
        esac
      done < "$endpoint_path"
      ;;
    *)
      . "$endpoint_path" 2>/dev/null || :
      ;;
  esac
}
if [ -n "$ORCA_AGENT_HOOK_ENDPOINT" ] && [ -r "$ORCA_AGENT_HOOK_ENDPOINT" ]; then
  load_hook_endpoint "$ORCA_AGENT_HOOK_ENDPOINT"
fi
if [ -z "$ORCA_AGENT_HOOK_PORT" ] || [ -z "$ORCA_AGENT_HOOK_TOKEN" ] || [ -z "$ORCA_PANE_KEY" ]; then
  spool_hook_event
  exit 0
fi
post_codex_hook() {
  curl_bin="$1"
  connect_timeout="${2:-0.5}"
  max_time="${3:-1.5}"
  if [ "${ORCA_AGENT_HOOK_TRANSPORT:-}" = "raw-json-v1" ] && command -v base64 >/dev/null 2>&1 && command -v tr >/dev/null 2>&1; then
    orca_hook_pack_metadata && {
      orca_hook_token_cfg=
      case "${ORCA_AGENT_HOOK_ENDPOINT:-}" in (*/*)
        orca_hook_token_cfg_cand="${ORCA_AGENT_HOOK_ENDPOINT%/*}/endpoint.curl"
        orca_hook_token_cfg_line=
        [ ! -r "$orca_hook_token_cfg_cand" ] || { IFS= read -r orca_hook_token_cfg_line; } 2>/dev/null < "$orca_hook_token_cfg_cand"
        [ "$orca_hook_token_cfg_line" != "header = \"X-Orca-Agent-Hook-Token: $ORCA_AGENT_HOOK_TOKEN\"" ] || orca_hook_token_cfg="$orca_hook_token_cfg_cand"
      ;; esac
      case "$curl_bin" in
        (*.exe)
          orca_win_tok_cfg= orca_win_meta_cfg= orca_win_tmp_cfg=
          [ -z "$orca_hook_token_cfg" ] || orca_win_tok_cfg=$(wslpath -w "$orca_hook_token_cfg" 2>/dev/null || true)
          [ -z "${orca_hook_meta_curl:-}" ] || [ ! -r "$orca_hook_meta_curl" ] || orca_win_meta_cfg=$(wslpath -w "$orca_hook_meta_curl" 2>/dev/null || true)
          if [ -n "$orca_win_tok_cfg" ] && [ -n "$orca_win_meta_cfg" ]; then
            printf '%s' "$payload" | LC_ALL= LC_NUMERIC=C "$curl_bin" -sS -X POST "http://127.0.0.1:${ORCA_AGENT_HOOK_PORT}/hook/codex" \
                --connect-timeout "${connect_timeout:-0.5}" --max-time "${max_time:-1.5}" \
                --noproxy "127.0.0.1" \
                -K "$orca_win_tok_cfg" \
                -K "$orca_win_meta_cfg" \
                -H "Content-Type: application/json" \
                -H "X-Orca-Agent-Hook-Meta-Encoding: base64" \
                -H "X-Orca-Agent-Process: ${orca_agent_process:-}" \
                -H "X-Orca-Tmux-Pane: ${orca_tmux_pane:-}" \
                --data-binary @-
          else
            orca_curl_tok="$ORCA_AGENT_HOOK_TOKEN"
            case "$orca_curl_tok" in (*[!A-Za-z0-9._:/-]*) orca_curl_tok=$(printf '%s' "$orca_curl_tok" | LC_ALL=C tr '\r\n' '  ' | LC_ALL=C sed 's/\\/\\\\/g; s/"/\\"/g') ;; esac
            umask 077
            orca_win_tmp_cfg=$(mktemp "${TMPDIR:-/tmp}/.orca-hook-curl.XXXXXX" 2>/dev/null) &&
            printf 'header = "X-Orca-Agent-Hook-Token: %s"\nheader = "X-Orca-Agent-Hook-Meta: %s"\n' "$orca_curl_tok" "$orca_hook_metadata" > "$orca_win_tmp_cfg" 2>/dev/null &&
            orca_win_tmp_path=$(wslpath -w "$orca_win_tmp_cfg" 2>/dev/null) &&
            printf '%s' "$payload" | LC_ALL= LC_NUMERIC=C "$curl_bin" -sS -X POST "http://127.0.0.1:${ORCA_AGENT_HOOK_PORT}/hook/codex" \
                --connect-timeout "${connect_timeout:-0.5}" --max-time "${max_time:-1.5}" \
                --noproxy "127.0.0.1" \
                -K "$orca_win_tmp_path" \
                -H "Content-Type: application/json" \
                -H "X-Orca-Agent-Hook-Meta-Encoding: base64" \
                -H "X-Orca-Agent-Process: ${orca_agent_process:-}" \
                -H "X-Orca-Tmux-Pane: ${orca_tmux_pane:-}" \
                --data-binary @-
            orca_win_rc=$?
            [ -z "$orca_win_tmp_cfg" ] || rm -f "$orca_win_tmp_cfg" 2>/dev/null || :
            (exit "$orca_win_rc")
          fi
          ;;
        (*)
          if [ -n "$orca_hook_token_cfg" ] && [ -n "${orca_hook_meta_curl:-}" ] && [ -r "$orca_hook_meta_curl" ]; then
            printf '%s' "$payload" | LC_ALL= LC_NUMERIC=C "$curl_bin" -sS -X POST "http://127.0.0.1:${ORCA_AGENT_HOOK_PORT}/hook/codex" \
                --connect-timeout "${connect_timeout:-0.5}" --max-time "${max_time:-1.5}" \
                --noproxy "127.0.0.1" \
                -K "$orca_hook_token_cfg" \
                -K "$orca_hook_meta_curl" \
                -H "Content-Type: application/json" \
                -H "X-Orca-Agent-Hook-Meta-Encoding: base64" \
                -H "X-Orca-Agent-Process: ${orca_agent_process:-}" \
                -H "X-Orca-Tmux-Pane: ${orca_tmux_pane:-}" \
                --data-binary @-
          else
            orca_curl_fd=/dev/fd/3; [ -d /dev/fd ] || orca_curl_fd=/proc/self/fd/3
            orca_curl_tok="$ORCA_AGENT_HOOK_TOKEN"
            case "$orca_curl_tok" in (*[!A-Za-z0-9._:/-]*) orca_curl_tok=$(printf '%s' "$orca_curl_tok" | LC_ALL=C tr '\r\n' '  ' | LC_ALL=C sed 's/\\/\\\\/g; s/"/\\"/g') ;; esac
            printf 'header = "X-Orca-Agent-Hook-Token: %s"\nheader = "X-Orca-Agent-Hook-Meta: %s"\n' "$orca_curl_tok" "$orca_hook_metadata" | { printf '%s' "$payload" | LC_ALL= LC_NUMERIC=C "$curl_bin" -sS -X POST "http://127.0.0.1:${ORCA_AGENT_HOOK_PORT}/hook/codex" \
                --connect-timeout "${connect_timeout:-0.5}" --max-time "${max_time:-1.5}" \
                --noproxy "127.0.0.1" \
                -K "$orca_curl_fd" \
                -H "Content-Type: application/json" \
                -H "X-Orca-Agent-Hook-Meta-Encoding: base64" \
                -H "X-Orca-Agent-Process: ${orca_agent_process:-}" \
                -H "X-Orca-Tmux-Pane: ${orca_tmux_pane:-}" \
                --data-binary @-; } 3<&0
          fi
          ;;
      esac
    }
  else
    case "$curl_bin" in
      (*.exe)
        orca_curl_tok="$ORCA_AGENT_HOOK_TOKEN"
        case "$orca_curl_tok" in (*[!A-Za-z0-9._:/-]*) orca_curl_tok=$(printf '%s' "$orca_curl_tok" | LC_ALL=C tr '\r\n' '  ' | LC_ALL=C sed 's/\\/\\\\/g; s/"/\\"/g') ;; esac
        orca_curl_launch="${ORCA_AGENT_LAUNCH_TOKEN:-}"
        case "$orca_curl_launch" in (*[!A-Za-z0-9._:/-]*) orca_curl_launch=$(printf '%s' "$orca_curl_launch" | LC_ALL=C tr '\r\n' '  ' | LC_ALL=C sed 's/\\/\\\\/g; s/"/\\"/g') ;; esac
        umask 077
        orca_win_tmp_cfg=$(mktemp "${TMPDIR:-/tmp}/.orca-hook-curl.XXXXXX" 2>/dev/null) &&
        printf 'header = "X-Orca-Agent-Hook-Token: %s"\ndata-urlencode = "launchToken=%s"\n' "$orca_curl_tok" "$orca_curl_launch" > "$orca_win_tmp_cfg" 2>/dev/null &&
        orca_win_tmp_path=$(wslpath -w "$orca_win_tmp_cfg" 2>/dev/null) &&
        printf '%s' "$payload" | LC_ALL= LC_NUMERIC=C "$curl_bin" -sS -X POST "http://127.0.0.1:${ORCA_AGENT_HOOK_PORT}/hook/codex" \
            --connect-timeout "${connect_timeout:-0.5}" --max-time "${max_time:-1.5}" \
            --noproxy "127.0.0.1" \
            -K "$orca_win_tmp_path" \
            -H "Content-Type: application/x-www-form-urlencoded" \
            --data-urlencode "paneKey=${ORCA_PANE_KEY}" \
            --data-urlencode "tabId=${ORCA_TAB_ID}" \
            --data-urlencode "worktreeId=${ORCA_WORKTREE_ID}" \
            --data-urlencode "env=${ORCA_AGENT_HOOK_ENV}" \
            --data-urlencode "version=${ORCA_AGENT_HOOK_VERSION}" \
            --data-urlencode "agentProcess=${orca_agent_process:-}" \
            --data-urlencode "tmuxPane=${orca_tmux_pane:-}" \
            --data-urlencode "payload@-"
        orca_win_rc=$?
        [ -z "$orca_win_tmp_cfg" ] || rm -f "$orca_win_tmp_cfg" 2>/dev/null || :
        (exit "$orca_win_rc")
        ;;
      (*)
        orca_curl_fd=/dev/fd/3; [ -d /dev/fd ] || orca_curl_fd=/proc/self/fd/3
        orca_curl_tok="$ORCA_AGENT_HOOK_TOKEN"
        case "$orca_curl_tok" in (*[!A-Za-z0-9._:/-]*) orca_curl_tok=$(printf '%s' "$orca_curl_tok" | LC_ALL=C tr '\r\n' '  ' | LC_ALL=C sed 's/\\/\\\\/g; s/"/\\"/g') ;; esac
        orca_curl_launch="${ORCA_AGENT_LAUNCH_TOKEN:-}"
        case "$orca_curl_launch" in (*[!A-Za-z0-9._:/-]*) orca_curl_launch=$(printf '%s' "$orca_curl_launch" | LC_ALL=C tr '\r\n' '  ' | LC_ALL=C sed 's/\\/\\\\/g; s/"/\\"/g') ;; esac
        printf 'header = "X-Orca-Agent-Hook-Token: %s"\ndata-urlencode = "launchToken=%s"\n' "$orca_curl_tok" "$orca_curl_launch" | { printf '%s' "$payload" | LC_ALL= LC_NUMERIC=C "$curl_bin" -sS -X POST "http://127.0.0.1:${ORCA_AGENT_HOOK_PORT}/hook/codex" \
            --connect-timeout "${connect_timeout:-0.5}" --max-time "${max_time:-1.5}" \
            --noproxy "127.0.0.1" \
            -K "$orca_curl_fd" \
            -H "Content-Type: application/x-www-form-urlencoded" \
            --data-urlencode "paneKey=${ORCA_PANE_KEY}" \
            --data-urlencode "tabId=${ORCA_TAB_ID}" \
            --data-urlencode "worktreeId=${ORCA_WORKTREE_ID}" \
            --data-urlencode "env=${ORCA_AGENT_HOOK_ENV}" \
            --data-urlencode "version=${ORCA_AGENT_HOOK_VERSION}" \
            --data-urlencode "agentProcess=${orca_agent_process:-}" \
            --data-urlencode "tmuxPane=${orca_tmux_pane:-}" \
            --data-urlencode "payload@-"; } 3<&0
        ;;
    esac
  fi
}
is_wsl_runtime() {
  [ -n "$WSL_DISTRO_NAME" ] && return 0
  grep -qiE "microsoft|wsl" /proc/sys/kernel/osrelease /proc/version 2>/dev/null
}
if post_codex_hook curl >/dev/null 2>&1; then
  exit 0
fi
if is_wsl_runtime; then
  windows_curl=$(command -v curl.exe 2>/dev/null || true)
  if [ -n "$windows_curl" ] && [ -x "$windows_curl" ]; then
    if post_codex_hook "$windows_curl" 3 5 >/dev/null 2>&1; then
      exit 0
    fi
    # post_codex_hook "$windows_curl" 3 5 >/dev/null 2>&1 || true
  fi
fi
spool_hook_event
exit 0
