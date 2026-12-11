#!/usr/bin/env bash
# CodeYing deployment root (CODEYING_ROOT) migration and switching tool.
# Supports two modes:
#   --move (default) : stop old stack, move/copy OLD_ROOT -> NEW_ROOT, recreate containers, update systemd & symlink
#   --switch-only    : switch running stack, systemd & symlink to an already prepared NEW_ROOT (e.g. cutover or rollback)

set -euo pipefail

MODE="move"
DRY_RUN=0
OLD_ROOT="${OLD_ROOT:-}"
NEW_ROOT="${NEW_ROOT:-}"
CONFIG_FILE=""
PROJECT_NAME="${COMPOSE_PROJECT_NAME:-codeying-stack}"
SYSTEMD_PREFIX="${CODEYING_SYSTEMD_PREFIX:-codeying}"

usage() {
  cat <<'EOF'
Usage:
  sudo codeying-switch-root.sh --to <NEW_ROOT> [options]
  sudo codeying-switch-root.sh --config <env-file> [options]

Options:
  --from <DIR>       Source CODEYING_ROOT (auto-detected from systemd or codeyingctl symlink if omitted)
  --to <DIR>         Target NEW_ROOT (absolute path)
  --config <FILE>    Optional env file defining OLD_ROOT / NEW_ROOT / MODE / COMPOSE_PROJECT_NAME
  --move             Move OLD_ROOT -> NEW_ROOT and switch (default)
  --switch-only      Do not move files; switch running stack & systemd to an existing NEW_ROOT
  --dry-run          Print planned actions without making changes
  -h, --help         Show this help

Examples:
  # 1. Switch systemd & running stack to an already initialized /mnt/xc/Xc-Ontology
  sudo /mnt/xc/Xc-Ontology/bin/codeying-switch-root.sh --switch-only --to /mnt/xc/Xc-Ontology

  # 2. Relocate /mnt/xc/Xc-Ontology to /data/Xc-Ontology
  sudo /mnt/xc/Xc-Ontology/bin/codeying-switch-root.sh --from /mnt/xc/Xc-Ontology --to /data/Xc-Ontology

  # 3. Use a config file (e.g. echo 'NEW_ROOT=/data/Xc-Ontology' > root.env)
  sudo /mnt/xc/Xc-Ontology/bin/codeying-switch-root.sh --config ./root.env --dry-run
EOF
}

die() { echo "[ERROR] $*" >&2; exit 1; }
info() { echo "[INFO] $*"; }
warn() { echo "[WARN] $*" >&2; }

run() {
  if [[ "$DRY_RUN" == "1" ]]; then
    echo "[DRY-RUN] $*"
  else
    "$@"
  fi
}

load_config_file() {
  local file="$1"
  [[ -f "$file" ]] || die "config file not found: $file"
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%%#*}"
    line="$(echo "$line" | xargs 2>/dev/null || true)"
    [[ -z "$line" || "$line" != *=* ]] && continue
    local k="${line%%=*}"
    local v="${line#*=}"
    v="${v%\"}" ; v="${v#\"}"
    v="${v%\'}" ; v="${v#\'}"
    case "$k" in
      OLD_ROOT) [[ -z "$OLD_ROOT" ]] && OLD_ROOT="$v" ;;
      NEW_ROOT|CODEYING_ROOT) [[ -z "$NEW_ROOT" ]] && NEW_ROOT="$v" ;;
      MODE) MODE="$v" ;;
      COMPOSE_PROJECT_NAME) PROJECT_NAME="$v" ;;
      CODEYING_SYSTEMD_PREFIX) SYSTEMD_PREFIX="$v" ;;
    esac
  done < "$file"
}

detect_old_root() {
  local unit="/etc/systemd/system/${SYSTEMD_PREFIX}-update-agent.service"
  if [[ -f "$unit" ]]; then
    local found
    found="$(grep -E '^Environment=CODEYING_ROOT=' "$unit" | head -n1 | cut -d= -f3- || true)"
    if [[ -n "$found" ]]; then
      echo "${found%/}"
      return 0
    fi
  fi
  if [[ -L /usr/local/bin/codeyingctl ]]; then
    local target
    target="$(readlink -f /usr/local/bin/codeyingctl 2>/dev/null || true)"
    if [[ -n "$target" ]]; then
      dirname "$(dirname "$target")"
      return 0
    fi
  fi
  echo "/opt/codeying"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --from) OLD_ROOT="${2:-}"; shift 2 ;;
    --to) NEW_ROOT="${2:-}"; shift 2 ;;
    --config) CONFIG_FILE="${2:-}"; shift 2 ;;
    --move) MODE="move"; shift ;;
    --switch-only) MODE="switch-only"; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1 (use --help)" ;;
  esac
done

[[ -n "$CONFIG_FILE" ]] && load_config_file "$CONFIG_FILE"
[[ -z "$OLD_ROOT" ]] && OLD_ROOT="$(detect_old_root)"
OLD_ROOT="${OLD_ROOT%/}"
NEW_ROOT="${NEW_ROOT%/}"

[[ -n "$NEW_ROOT" ]] || die "missing --to <NEW_ROOT> (or NEW_ROOT in --config)"
[[ "$NEW_ROOT" == /* ]] || die "NEW_ROOT must be an absolute path: $NEW_ROOT"
[[ "$OLD_ROOT" == /* ]] || die "OLD_ROOT must be an absolute path: $OLD_ROOT"

case "$NEW_ROOT" in
  ""|"/"|"/opt"|"/mnt"|"/home"|"/root"|"/var"|"/etc"|"/usr"|"/tmp")
    die "refusing unsafe top-level NEW_ROOT: $NEW_ROOT"
    ;;
esac

if [[ "$MODE" != "move" && "$MODE" != "switch-only" ]]; then
  die "invalid MODE: $MODE (expected move or switch-only)"
fi

if [[ "$DRY_RUN" != "1" && "$(id -u)" -ne 0 ]]; then
  die "please run with sudo (required to update systemd units, symlinks, and preserve container data ownership)"
fi

if [[ "$MODE" == "move" ]]; then
  [[ "$OLD_ROOT" != "$NEW_ROOT" ]] || die "OLD_ROOT and NEW_ROOT are identical: $NEW_ROOT"
  [[ "$NEW_ROOT" != "$OLD_ROOT"/* ]] || die "NEW_ROOT cannot be inside OLD_ROOT"
  [[ -d "$OLD_ROOT" ]] || die "OLD_ROOT does not exist: $OLD_ROOT"
  [[ -f "$OLD_ROOT/config/user.env" ]] || die "OLD_ROOT does not look like a CodeYing root (missing config/user.env): $OLD_ROOT"
  if [[ -e "$NEW_ROOT" && -n "$(ls -A "$NEW_ROOT" 2>/dev/null || true)" ]]; then
    die "NEW_ROOT already exists and is not empty: $NEW_ROOT (use --switch-only if already prepared)"
  fi
else
  [[ -f "$NEW_ROOT/config/user.env" ]] || die "NEW_ROOT missing config/user.env: $NEW_ROOT"
  [[ -x "$NEW_ROOT/bin/codeyingctl" ]] || die "NEW_ROOT missing executable bin/codeyingctl: $NEW_ROOT"
  [[ -d "$NEW_ROOT/platform/current" ]] || die "NEW_ROOT missing platform/current: $NEW_ROOT"
fi

info "Mode        : $MODE $( [[ "$DRY_RUN" == "1" ]] && echo '(DRY-RUN)' )"
info "OLD_ROOT    : $OLD_ROOT"
info "NEW_ROOT    : $NEW_ROOT"
info "Compose Proj: $PROJECT_NAME"
info "Systemd Pfx : $SYSTEMD_PREFIX"

# 1. Stop update agent & backup timer
info "[1/6] Stopping ${SYSTEMD_PREFIX}-update-agent.service..."
if systemctl list-unit-files "${SYSTEMD_PREFIX}-update-agent.service" >/dev/null 2>&1; then
  run systemctl stop "${SYSTEMD_PREFIX}-update-agent.service" || true
fi

# 2. Stop running containers belonging ONLY to this compose project
info "[2/6] Stopping Docker containers for project '${PROJECT_NAME}'..."
CONTAINERS="$(docker ps -aq --filter "label=com.docker.compose.project=${PROJECT_NAME}" 2>/dev/null || true)"
if [[ -n "$CONTAINERS" ]]; then
  if [[ "$DRY_RUN" == "1" ]]; then
    echo "[DRY-RUN] docker stop & rm containers: $(echo "$CONTAINERS" | wc -w) container(s)"
  else
    docker stop $CONTAINERS >/dev/null
    docker rm $CONTAINERS >/dev/null
  fi
else
  info "No existing containers found for project '${PROJECT_NAME}'."
fi

# 3. Move or copy directory when MODE == move
if [[ "$MODE" == "move" ]]; then
  info "[3/6] Relocating ${OLD_ROOT} -> ${NEW_ROOT}..."
  PARENT_DIR="$(dirname "$NEW_ROOT")"
  run mkdir -p "$PARENT_DIR"
  run chmod a+rx "$PARENT_DIR" 2>/dev/null || true

  OLD_DEV="$(stat -c '%d' "$OLD_ROOT" 2>/dev/null || echo 'a')"
  NEW_DEV="$(stat -c '%d' "$PARENT_DIR" 2>/dev/null || echo 'b')"
  if [[ "$OLD_DEV" == "$NEW_DEV" ]]; then
    info "Same filesystem detected; using atomic mv."
    [[ -d "$NEW_ROOT" ]] && run rmdir "$NEW_ROOT"
    run mv "$OLD_ROOT" "$NEW_ROOT"
  else
    info "Cross-filesystem move detected; using rsync -aHAX --numeric-ids (OLD_ROOT kept intact as backup)."
    command -v rsync >/dev/null 2>&1 || die "rsync is required for cross-filesystem relocation"
    run mkdir -p "$NEW_ROOT"
    run rsync -aHAX --numeric-ids "${OLD_ROOT}/" "${NEW_ROOT}/"
    warn "Cross-filesystem copy finished. Original ${OLD_ROOT} was kept intact; delete it manually after verification."
  fi
else
  info "[3/6] --switch-only mode: skipping file move."
  PARENT_DIR="$(dirname "$NEW_ROOT")"
  run chmod a+rx "$PARENT_DIR" 2>/dev/null || true
fi

# 4. Warn if user.env has any custom host absolute paths
info "[4/6] Checking ${NEW_ROOT}/config/user.env for host absolute path overrides..."
ENV_CHECK_FILE="${NEW_ROOT}/config/user.env"
[[ "$DRY_RUN" == "1" && ! -f "$ENV_CHECK_FILE" ]] && ENV_CHECK_FILE="${OLD_ROOT}/config/user.env"
if [[ -f "$ENV_CHECK_FILE" ]]; then
  CUSTOM_PATHS="$(grep -E '^(BACKUP_SECONDARY_DIR|TLS_CERT_FILE|TLS_KEY_FILE)=.+' "$ENV_CHECK_FILE" || true)"
  if [[ -n "$CUSTOM_PATHS" ]]; then
    warn "Found non-empty host path setting(s) in user.env (verify if they need updating):"
    echo "$CUSTOM_PATHS"
  else
    info "No custom host absolute paths found in user.env."
  fi
fi

# 5. Re-render runtime config and start stack from NEW_ROOT
info "[5/6] Rendering runtime config and starting stack from ${NEW_ROOT}..."
if [[ "$DRY_RUN" == "1" ]]; then
  echo "[DRY-RUN] CODEYING_ROOT=${NEW_ROOT} ${NEW_ROOT}/bin/codeyingctl render-config"
  echo "[DRY-RUN] CODEYING_ROOT=${NEW_ROOT} source ${NEW_ROOT}/bin/codeying-lib.sh && compose up -d --force-recreate --remove-orphans && write_stack_status"
else
  CODEYING_ROOT="${NEW_ROOT}" "${NEW_ROOT}/bin/codeyingctl" render-config
  bash -c '
    set -euo pipefail
    export CODEYING_ROOT="$1"
    export COMPOSE_PROJECT_NAME="$2"
    source "${CODEYING_ROOT}/bin/codeying-lib.sh"
    compose up -d --force-recreate --remove-orphans
    write_stack_status
  ' _ "${NEW_ROOT}" "${PROJECT_NAME}"
fi

# 6. Update systemd units, /usr/local/bin/codeyingctl symlink, and restart update agent
info "[6/6] Updating systemd units and /usr/local/bin/codeyingctl -> ${NEW_ROOT}..."
if [[ "$DRY_RUN" == "1" ]]; then
  echo "[DRY-RUN] Rewrite /etc/systemd/system/${SYSTEMD_PREFIX}-update-agent.service & ${SYSTEMD_PREFIX}-backup.service with CODEYING_ROOT=${NEW_ROOT}"
  echo "[DRY-RUN] ln -sfn ${NEW_ROOT}/bin/codeyingctl /usr/local/bin/codeyingctl"
  echo "[DRY-RUN] systemctl daemon-reload && systemctl restart ${SYSTEMD_PREFIX}-update-agent.service"
else
  for name in update-agent.service backup.service; do
    src="${NEW_ROOT}/bin/codeying-${name}"
    dst="/etc/systemd/system/${SYSTEMD_PREFIX}-${name}"
    if [[ -f "$src" ]]; then
      sed -e "s#/opt/codeying#${NEW_ROOT}#g" \
          -e "s#codeying-backup.service#${SYSTEMD_PREFIX}-backup.service#g" \
          "$src" > "$dst"
    fi
  done
  ln -sfn "${NEW_ROOT}/bin/codeyingctl" /usr/local/bin/codeyingctl
  systemctl daemon-reload
  systemctl enable --now "${SYSTEMD_PREFIX}-update-agent.service" >/dev/null 2>&1 || systemctl restart "${SYSTEMD_PREFIX}-update-agent.service"
  info "Systemd service restarted: ${SYSTEMD_PREFIX}-update-agent.service"

  # Quick health verification
  info "Waiting for backend & gateway health..."
  for i in $(seq 1 30); do
    bst="$(docker inspect -f '{{.State.Health.Status}}' "${PROJECT_NAME}-backend-1" 2>/dev/null || echo starting)"
    gst="$(docker inspect -f '{{.State.Health.Status}}' "${PROJECT_NAME}-gateway-1" 2>/dev/null || echo starting)"
    if [[ "$bst" == "healthy" && "$gst" == "healthy" ]]; then
      info "Switch complete! backend=healthy, gateway=healthy, CODEYING_ROOT=${NEW_ROOT}"
      exit 0
    fi
    sleep 3
  done
  warn "Services started, but backend/gateway still warming up (backend=${bst:-unknown}, gateway=${gst:-unknown}). Check: docker ps"
fi
