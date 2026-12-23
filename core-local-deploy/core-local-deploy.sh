#!/usr/bin/env bash
# core-local-deploy — start a CORElet project locally
# Usage: core-local-deploy <corelet-name> [--teardown|--teardown-v|--redeploy|--restart-dev] [--tail-logs]
#
# Install:
#   chmod +x ~/Projects/core-scripts/core-local-deploy/core-local-deploy.sh
#   sudo ln -s ~/Projects/core-scripts/core-local-deploy/core-local-deploy.sh /usr/local/bin/core-local-deploy
#   echo 'source /usr/local/bin/core-local-deploy' >> ~/.bashrc  # or ~/.zshrc

# ── known CORElets ────────────────────────────────────────────────────────────

CORELETS=(
  corelet-ta
  corelet-ztac
  corelet-auth-mgmt
  corelet-user-settings
  corelet-tenant-provisioning
  corelet-audit-log-viewer
)

# ── shell completion (sourced once by .bashrc / .zshrc) ───────────────────────

if [[ "${BASH_SOURCE[0]:-}" != "$0" ]] || [[ "${ZSH_EVAL_CONTEXT:-}" == *:file* ]]; then
  if [[ -n "${ZSH_VERSION:-}" ]]; then
    _core_local_deploy_complete() {
      if (( CURRENT == 2 )); then compadd "$@" -- $CORELETS
      elif (( CURRENT == 3 )); then compadd "$@" -- --teardown --teardown-v --redeploy --restart-dev --sidecar --tail-logs
      elif (( CURRENT == 4 )); then compadd "$@" -- --tail-logs
      fi
    }
    compdef _core_local_deploy_complete core-local-deploy
  else
    _core_local_deploy_complete() {
      local cur="${COMP_WORDS[COMP_CWORD]}"
      if [[ COMP_CWORD -eq 1 ]]; then COMPREPLY=( $(compgen -W "${CORELETS[*]}" -- "$cur") )
      elif [[ COMP_CWORD -eq 2 ]]; then COMPREPLY=( $(compgen -W "--teardown --teardown-v --redeploy --restart-dev --sidecar --tail-logs" -- "$cur") )
      elif [[ COMP_CWORD -eq 3 ]]; then COMPREPLY=( $(compgen -W "--tail-logs" -- "$cur") )
      fi
    }
    complete -F _core_local_deploy_complete core-local-deploy
  fi
  return 0
fi

# ── strict mode ───────────────────────────────────────────────────────────────

set -euo pipefail

# ── helpers ───────────────────────────────────────────────────────────────────

die()  { echo "❌  $*" >&2; exit 1; }
info() { echo "▶  $*"; }
ok()   { echo "✅  $*"; }

# Go services are built to this dir (kept out of the repo) and run from there, so their
# command line does not contain $IMAGES_DIR; stop them by binary path instead.
GO_BIN_DIR=/tmp/core-local-deploy/bin

# ── args & roots ──────────────────────────────────────────────────────────────

CORELET="${1:-}"
[[ -n "$CORELET" ]] || die "Usage: core-local-deploy <corelet-name> [--teardown|--teardown-v|--redeploy|--restart-dev] [--sidecar '<image> [KEY=VAL]'] [--tail-logs]  (must match the repo name)"

TEARDOWN=false
TEARDOWN_V=false
REDEPLOY=false
RESTART_DEV=false
TAIL_LOGS=false
SIDECARS=()

_args=("${@:2}")
_i=0
while (( _i < ${#_args[@]} )); do
  _arg="${_args[$_i]}"
  case "$_arg" in
    --teardown)    TEARDOWN=true ;;
    --teardown-v)  TEARDOWN_V=true ;;
    --redeploy)    REDEPLOY=true ;;
    --restart-dev) RESTART_DEV=true ;;
    --tail-logs)   TAIL_LOGS=true ;;
    --sidecar)
      (( ++_i ))
      _entry="${_args[$_i]:-}"
      [[ -n "$_entry" ]] || die "--sidecar requires an argument, e.g. --sidecar 'corelet-auth-mgmt-ui PORT=3003'"
      SIDECARS+=("$_entry")
      ;;
    *) die "Unknown flag: $_arg" ;;
  esac
  (( ++_i ))
done
unset _arg _args _i _entry

CORELET_ROOT=~/Projects/$CORELET
[[ -d "$CORELET_ROOT" ]] || die "Could not find CORElet project root: $CORELET_ROOT"

IMAGES_DIR="$CORELET_ROOT/images"
UI_DIR="$IMAGES_DIR/${CORELET}-ui"
API_DIR="$IMAGES_DIR/${CORELET}-api"

# ── teardown ──────────────────────────────────────────────────────────────────

do_teardown() {
  info "Tearing down $CORELET…"
  echo

  info "Stopping dev servers…"
  pids=$(pgrep -f "$IMAGES_DIR" 2>/dev/null || true)
  if [[ -n "$pids" ]]; then
    echo "$pids" | xargs kill 2>/dev/null && ok "Dev server processes killed" || info "Some processes could not be killed (may have already exited)"
  else
    info "No dev server processes found under $IMAGES_DIR"
  fi
  pkill -f "$GO_BIN_DIR/${CORELET}-" 2>/dev/null && ok "Go service processes killed" || true
  rm -f /tmp/core-local-deploy/${CORELET}-*.log
  ok "Log files removed"

  echo
  info "Bringing down Docker services…"
  pushd "$CORELET_ROOT" > /dev/null
  if $TEARDOWN_V; then
    docker compose --env-file .env.local.docker -f docker-compose.dev.yml down -v
  else
    docker compose --env-file .env.local.docker -f docker-compose.dev.yml down
  fi
  popd > /dev/null
  ok "Docker services down"

  echo
  ok "Teardown complete for $CORELET."
}

if $TEARDOWN || $TEARDOWN_V; then
  do_teardown
  exit 0
fi

if $REDEPLOY; then
  do_teardown
  echo
  info "Redeploying $CORELET…"
  echo
fi

do_restart_dev() {
  info "Restarting dev servers for $CORELET…"
  echo

  info "Stopping dev server processes…"
  pids=$(pgrep -f "$IMAGES_DIR" 2>/dev/null || true)
  if [[ -n "$pids" ]]; then
    echo "$pids" | xargs kill 2>/dev/null \
      && ok "Dev server processes killed" \
      || info "Some processes could not be killed (may have already exited)"
  else
    info "No dev server processes found under $IMAGES_DIR"
  fi
  pkill -f "$GO_BIN_DIR/${CORELET}-" 2>/dev/null && ok "Go service processes killed" || true

  rm -f /tmp/core-local-deploy/${CORELET}-*.log
  ok "Log files cleared"
  echo
}

if $RESTART_DEV; then
  do_restart_dev
  # fall through — sanity checks + open_term calls run as normal,
  # but Docker compose is skipped (see guard below)
fi

# ── sanity checks ─────────────────────────────────────────────────────────────

[[ -f "$CORELET_ROOT/.env.local.docker"      ]] || die "Missing env file: $CORELET_ROOT/.env.local.docker"
[[ -f "$CORELET_ROOT/docker-compose.dev.yml" ]] || die "Missing compose file: $CORELET_ROOT/docker-compose.dev.yml"
[[ -d "$UI_DIR"                              ]] || die "Missing UI image dir: $UI_DIR"
[[ -d "$API_DIR"                             ]] || die "Missing API image dir: $API_DIR"

bash -c "set -a; source $(printf '%q' "$CORELET_ROOT/.env.local.docker"); set +a" 2>/dev/null \
  || die "Env file failed to source: $CORELET_ROOT/.env.local.docker (check for syntax errors)"

# ── discover optional services ────────────────────────────────────────────────

EXTRA_SERVICES=()
while IFS= read -r -d '' svc_dir; do
  name="$(basename "$svc_dir")"
  [[ "$name" == "${CORELET}-ui"  ]] && continue
  [[ "$name" == "${CORELET}-api" ]] && continue
  EXTRA_SERVICES+=("$svc_dir")
done < <(find "$IMAGES_DIR" -maxdepth 1 -type d -name "${CORELET}-*" -print0 | sort -z)

# ── step 1: docker compose ────────────────────────────────────────────────────

if ! $RESTART_DEV; then
  info "Starting Docker services…"
  pushd "$CORELET_ROOT" > /dev/null
  docker compose --env-file .env.local.docker -f docker-compose.dev.yml up -d || true
  popd > /dev/null
  ok "Docker services up"
  echo
fi

# ── step 2: terminal launcher ─────────────────────────────────────────────────

BG_PIDS=()
BG_NAMES=()

open_term() {
  local title="$1"; shift
  local dir="$1";  shift
  local cmd="$*"

  local shell_cmd="cd $(printf '%q' "$dir") && $cmd; echo; echo '--- process exited (press Enter to close) ---'; read"

  if command -v kitty &>/dev/null; then
    kitty --title "$title" bash -c "$shell_cmd" &
  elif command -v wezterm &>/dev/null; then
    wezterm start --cwd "$dir" -- bash -c "$shell_cmd" &
  elif command -v gnome-terminal &>/dev/null; then
    gnome-terminal --title="$title" -- bash -c "$shell_cmd" &
  elif command -v x-terminal-emulator &>/dev/null; then
    x-terminal-emulator -T "$title" -e bash -c "$shell_cmd" &
  elif command -v osascript &>/dev/null; then
    osascript -e "
      tell application \"Terminal\"
        do script \"cd $(printf '%q' "$dir") && $cmd\"
        set custom title of front window to \"$title\"
        activate
      end tell"
  else
    local log="/tmp/core-local-deploy/${title}.log"
    mkdir -p "/tmp/core-local-deploy"
    info "No GUI terminal found — running '$title' in background. Log: $log"
    (cd "$dir" && eval "$cmd") > "$log" 2>&1 &
    BG_PIDS+=($!)
    BG_NAMES+=("$title")
    echo "  PID $! → $log"
  fi
}

SOURCE_ENV="set -a && source $(printf '%q' "$CORELET_ROOT/.env.local.docker") && set +a"

# ── step 3: UI dev server ─────────────────────────────────────────────────────

info "Starting UI dev server…  ($UI_DIR)"
open_term "${CORELET}-ui" "$UI_DIR" "$SOURCE_ENV && npm run dev"
ok "UI dev server launched"

# ── step 4: API dev server ────────────────────────────────────────────────────

info "Starting API dev server… ($API_DIR)"
open_term "${CORELET}-api" "$API_DIR" "$SOURCE_ENV && ./mvnw clean mn:run"
ok "API dev server launched"

# ── step 5: optional sidecars (--sidecar) ────────────────────────────────────
# Each --sidecar '<image-dir-name> [KEY=VALUE ...]' starts a service from
# another corelet. The image-dir-name must follow the <corelet-name>-<suffix>
# convention; the script derives ~/Projects/<corelet-name> as the root and uses
# that corelet's own .env.local.docker. KEY=VALUE pairs are prepended to the
# run command as inline env overrides (e.g. PORT=3003, CORELET_AUDIT_ENABLED=false).

if (( ${#SIDECARS[@]} > 0 )); then
  for _entry in "${SIDECARS[@]}"; do
    read -r _svc_image _overrides <<< "$_entry"
    _svc_corelet="${_svc_image%-*}"                     # e.g. corelet-auth-mgmt-ui → corelet-auth-mgmt
    _svc_root="$HOME/Projects/$_svc_corelet"
    _svc_dir="$_svc_root/images/$_svc_image"
    _svc_env="$_svc_root/.env.local.docker"

    if [[ ! -d "$_svc_dir" ]]; then
      echo "  ⚠️  Sidecar dir not found: $_svc_dir — skipping."; continue
    fi
    if [[ ! -f "$_svc_env" ]]; then
      echo "  ⚠️  Sidecar env file not found: $_svc_env — skipping."; continue
    fi

    _svc_src="set -a && source $(printf '%q' "$_svc_env") && set +a"

    if   [[ -f "$_svc_dir/package.json" ]]; then _run="npm run dev"
    elif [[ -f "$_svc_dir/mvnw"         ]]; then _run="./mvnw clean mn:run"
    elif [[ -f "$_svc_dir/Makefile"     ]]; then _run="make run"
    elif [[ -f "$_svc_dir/start.sh"     ]]; then _run="bash start.sh"
    else echo "  ⚠️  Don't know how to start $_svc_image — skipping."; continue
    fi

    info "Starting sidecar: $_svc_image  ($_svc_dir)"
    if [[ -n "$_overrides" ]]; then
      open_term "$_svc_image" "$_svc_dir" "$_svc_src && $_overrides $_run"
    else
      open_term "$_svc_image" "$_svc_dir" "$_svc_src && $_run"
    fi
    ok "$_svc_image launched"
  done
  unset _entry _svc_image _overrides _svc_corelet _svc_root _svc_dir _svc_env _svc_src _run
  echo
fi

# ── step 6: optional extra services ──────────────────────────────────────────

for svc_dir in "${EXTRA_SERVICES[@]}"; do
  svc_name="$(basename "$svc_dir")"
  info "Starting extra service: $svc_name  ($svc_dir)"

  if [[ -f "$svc_dir/package.json" ]]; then
    run_cmd="$SOURCE_ENV && npm run dev"
  elif [[ -f "$svc_dir/mvnw" ]]; then
    run_cmd="$SOURCE_ENV && ./mvnw clean mn:run"
  elif [[ -f "$svc_dir/go.mod" ]]; then
    # Go service: built outside the repo, then run on GO_SERVICE_PORT (default 9080) with the
    # management port one above. The corelet's own API usually holds 9090 and the env file's
    # PORT is meant for the UI, so both are overridden here. Set GO_SERVICE_PORT in
    # .env.local.docker to use a different port.
    _go_bin="$GO_BIN_DIR/$svc_name"
    run_cmd="$SOURCE_ENV && mkdir -p $GO_BIN_DIR && go build -o $_go_bin . && P=\${GO_SERVICE_PORT:-9080} && PORT=\$P MANAGEMENT_PORT=\$((P+1)) $_go_bin"
  elif [[ -f "$svc_dir/Makefile" ]]; then
    run_cmd="$SOURCE_ENV && make run"
  elif [[ -f "$svc_dir/start.sh" ]]; then
    run_cmd="$SOURCE_ENV && bash start.sh"
  else
    echo "  ⚠️  Don't know how to start $svc_name — skipping. Add a start.sh to auto-detect."
    continue
  fi

  open_term "$svc_name" "$svc_dir" "$run_cmd"
  ok "$svc_name launched"
done

echo
ok "All services started for $CORELET."

# ── step 7: verify background processes ──────────────────────────────────────

if (( ${#BG_PIDS[@]} > 0 )); then
  sleep 2
  any_failed=false
  for i in "${!BG_PIDS[@]}"; do
    pid="${BG_PIDS[$i]}"
    name="${BG_NAMES[$i]}"
    if ! kill -0 "$pid" 2>/dev/null; then
      echo "❌  ${name} failed to start (PID ${pid} exited). Log: /tmp/core-local-deploy/${name}.log" >&2
      any_failed=true
    fi
  done
  if $any_failed; then
    die "One or more services failed. Fix the issue then run: core-local-deploy $CORELET --redeploy"
  fi
fi

echo "   Tear down      : core-local-deploy $CORELET --teardown"
echo "              -v  : core-local-deploy $CORELET --teardown-v"
echo "   Redeploy       : core-local-deploy $CORELET --redeploy"
echo "   Restart dev    : core-local-deploy $CORELET --restart-dev"

# ── step 8: tail logs ─────────────────────────────────────────────────────────

if $TAIL_LOGS; then
  if (( ${#BG_NAMES[@]} == 0 )); then
    info "Logs are in terminal windows; --tail-logs only works in background mode."
  else
    log_files=()
    for _name in "${BG_NAMES[@]}"; do
      log_files+=("/tmp/core-local-deploy/${_name}.log")
    done
    echo
    info "Tailing logs (Ctrl-C to stop)…"
    tail -f "${log_files[@]}"
  fi
fi