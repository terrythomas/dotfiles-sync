#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
ENV_FILE="$SCRIPT_DIR/.env"
LOG_FILE="$HOME/dotfiles-sync.log"
CACHE_DIR="$HOME/.cache/dotfiles-sync"
LAUNCHD_PLIST_TEMPLATE="$SCRIPT_DIR/com.dotfiles.sync.plist"

mkdir -p "$CACHE_DIR"

log() {
  printf "%s %s\n" "$(date '+%Y-%m-%d %H:%M:%S')" "$*" | tee -a "$LOG_FILE" >/dev/null
}

load_env() {
  if [[ -f "$ENV_FILE" ]]; then
    set -a
    # shellcheck disable=SC1090
    . "$ENV_FILE"
    set +a
  fi
}

expand_path() {
  local p="$1"
  if [[ "$p" == ~* ]]; then
    printf "%s" "${p/#\~/$HOME}"
  else
    printf "%s" "$p"
  fi
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1
}

prompt_install() {
  local name="$1"
  local hint="$2"
  log "Missing dependency: $name"
  printf "Missing dependency: %s\nInstall suggestion: %s\n" "$name" "$hint"
}

setup_remotes() {
  if [[ -n "${REMOTE_GITHUB_URL:-}" ]]; then
    if git remote get-url github >/dev/null 2>&1; then
      git remote set-url github "$REMOTE_GITHUB_URL"
    else
      git remote add github "$REMOTE_GITHUB_URL"
    fi
  fi
  if [[ -n "${REMOTE_BITBUCKET_URL:-}" ]]; then
    if git remote get-url bitbucket >/dev/null 2>&1; then
      git remote set-url bitbucket "$REMOTE_BITBUCKET_URL"
    else
      git remote add bitbucket "$REMOTE_BITBUCKET_URL"
    fi
  fi
}

current_branch() {
  local branch
  branch="$(git symbolic-ref --short HEAD 2>/dev/null || true)"
  if [[ -z "$branch" ]]; then
    branch="main"
  fi
  printf "%s" "$branch"
}

has_conflicts() {
  git ls-files -u | grep -q .
}

has_unstaged_changes() {
  [[ -n "$(git status --porcelain)" ]]
}

stash_local_changes() {
  if has_unstaged_changes; then
    git stash push -u -m "dotfiles-sync-auto-$(date '+%Y%m%d%H%M%S')" >/dev/null 2>&1
    return 0
  fi
  return 1
}

pop_latest_sync_stash() {
  local stash_ref
  stash_ref="$(git stash list | head -n 1 | cut -d: -f1 || true)"
  if [[ -n "$stash_ref" ]] && git stash list | head -n 1 | grep -q "dotfiles-sync-auto-"; then
    git stash pop "$stash_ref" >/dev/null 2>&1 || true
    return 0
  fi
  return 1
}

rebase_in_progress() {
  [[ -d .git/rebase-apply || -d .git/rebase-merge ]]
}

ai_helper_cmd() {
  local helper
  helper=""

  if need_cmd codex; then
    helper="codex --prompt"
  fi

  if [[ -z "$helper" ]] && need_cmd rovodev; then
    if rovodev --help 2>/dev/null | grep -q "--prompt"; then
      helper="rovodev --prompt"
    elif rovodev --help 2>/dev/null | grep -q "--stdin"; then
      helper="rovodev --stdin"
    fi
  fi

  printf "%s" "$helper"
}

summarize_with_ai() {
  local file="$1"
  local diff_text="$2"
  local helper
  helper="$(ai_helper_cmd)"

  if [[ -z "$helper" ]]; then
    return 1
  fi

  printf "Summarizing %s with AI...\n" "$file"
  if [[ "$helper" == *"--prompt"* ]]; then
    "$helper" "Explain the differences in plain English so a non-developer can choose local vs remote.\n\n${diff_text}" 2>/dev/null
  else
    printf "Explain the differences in plain English so a non-developer can choose local vs remote.\n\n%s" "$diff_text" | eval "$helper" 2>/dev/null
  fi
}

find_terminal_cmd() {
  if need_cmd xdg-terminal; then
    printf "%s" "xdg-terminal"
    return 0
  fi

  for t in x-terminal-emulator gnome-terminal konsole alacritty kitty xterm; do
    if need_cmd "$t"; then
      printf "%s" "$t"
      return 0
    fi
  done

  return 1
}

open_terminal_and_run() {
  local cmd="$1"

  if [[ "$(uname -s)" == "Darwin" ]]; then
    osascript -e "tell application \"Terminal\" to do script \"$cmd\"" >/dev/null 2>&1
    return 0
  fi

  local term
  if term="$(find_terminal_cmd)"; then
    "$term" -e bash -lc "$cmd" >/dev/null 2>&1 &
    return 0
  fi

  return 1
}

notify_conflict() {
  local msg="$1"
  if [[ "$(uname -s)" == "Darwin" ]]; then
    if need_cmd terminal-notifier; then
      terminal-notifier -title "Dotfiles Sync" -message "$msg" -execute "$SCRIPT_PATH --review" >/dev/null 2>&1
      return 0
    fi
    osascript -e "display notification \"$msg\" with title \"Dotfiles Sync\"" >/dev/null 2>&1
    return 0
  fi

  if need_cmd notify-send; then
    if notify-send --help 2>/dev/null | grep -q "--action"; then
      local action
      action="$(notify-send --action=review "Dotfiles Sync" "$msg" --wait 2>/dev/null || true)"
      if [[ "$action" == "review" ]]; then
        open_terminal_and_run "$SCRIPT_PATH --review"
        return 0
      fi
    else
      notify-send "Dotfiles Sync" "$msg" >/dev/null 2>&1
    fi
  fi

  return 0
}

render_launchd_plist() {
  local plist_path
  plist_path="$HOME/Library/LaunchAgents/com.dotfiles.sync.plist"

  if [[ ! -f "$LAUNCHD_PLIST_TEMPLATE" ]]; then
    printf "Missing launchd template: %s\n" "$LAUNCHD_PLIST_TEMPLATE"
    exit 1
  fi

  sed \
    -e "s|__SCRIPT_PATH__|$SCRIPT_PATH|g" \
    -e "s|__SCRIPT_DIR__|$SCRIPT_DIR|g" \
    -e "s|__LOG_OUT__|$HOME/dotfiles-sync.launchd.out.log|g" \
    -e "s|__LOG_ERR__|$HOME/dotfiles-sync.launchd.err.log|g" \
    "$LAUNCHD_PLIST_TEMPLATE" >"$plist_path"
}

warn_missing_launchd_plist() {
  if [[ "$(uname -s)" != "Darwin" ]]; then
    return 0
  fi

  local plist_path
  plist_path="$HOME/Library/LaunchAgents/com.dotfiles.sync.plist"

  if [[ -f "$plist_path" ]]; then
    return 0
  fi

  local msg
  msg="Launchd schedule not installed. Run: $SCRIPT_PATH --install-launchd"
  printf "Warning: %s\n" "$msg"

  if need_cmd terminal-notifier; then
    terminal-notifier -title "Dotfiles Sync" -message "$msg" >/dev/null 2>&1
    return 0
  fi

  osascript -e "display notification \"$msg\" with title \"Dotfiles Sync\"" >/dev/null 2>&1 || true
}

install_launchd() {
  if [[ "$(uname -s)" != "Darwin" ]]; then
    printf "launchd install is only supported on macOS.\n"
    exit 1
  fi

  local launch_dir plist_path
  launch_dir="$HOME/Library/LaunchAgents"
  plist_path="$launch_dir/com.dotfiles.sync.plist"

  mkdir -p "$launch_dir"

  render_launchd_plist

  if launchctl list | grep -q "com.dotfiles.sync"; then
    launchctl unload "$plist_path" >/dev/null 2>&1 || true
  fi
  launchctl load "$plist_path"

  printf "Installed launchd plist at: %s\n" "$plist_path"
}

remove_launchd() {
  if [[ "$(uname -s)" != "Darwin" ]]; then
    printf "launchd remove is only supported on macOS.\n"
    exit 1
  fi

  local plist_path
  plist_path="$HOME/Library/LaunchAgents/com.dotfiles.sync.plist"

  if [[ -f "$plist_path" ]]; then
    if launchctl list | grep -q "com.dotfiles.sync"; then
      launchctl unload "$plist_path" >/dev/null 2>&1 || true
    fi
    rm -f "$plist_path"
    printf "Removed launchd plist at: %s\n" "$plist_path"
  else
    printf "No launchd plist found at: %s\n" "$plist_path"
  fi
}

install_systemd_timer() {
  if [[ "$(uname -s)" != "Linux" ]]; then
    printf "systemd timer install is only supported on Linux.\n"
    exit 1
  fi

  local systemd_dir service_path timer_path
  systemd_dir="$HOME/.config/systemd/user"
  service_path="$systemd_dir/dotfiles-sync.service"
  timer_path="$systemd_dir/dotfiles-sync.timer"

  mkdir -p "$systemd_dir"

  cat <<EOF >"$service_path"
[Unit]
Description=Dotfiles Sync

[Service]
Type=oneshot
WorkingDirectory=$SCRIPT_DIR
ExecStart=$SCRIPT_PATH
EOF

  cat <<EOF >"$timer_path"
[Unit]
Description=Dotfiles Sync (daily)

[Timer]
OnBootSec=5m
OnUnitActiveSec=1d
Persistent=true

[Install]
WantedBy=timers.target
EOF

  systemctl --user daemon-reload
  systemctl --user enable --now dotfiles-sync.timer

  printf "Installed systemd user timer at: %s\n" "$timer_path"
}

remove_systemd_timer() {
  if [[ "$(uname -s)" != "Linux" ]]; then
    printf "systemd timer remove is only supported on Linux.\n"
    exit 1
  fi

  systemctl --user disable --now dotfiles-sync.timer >/dev/null 2>&1 || true

  local systemd_dir service_path timer_path
  systemd_dir="$HOME/.config/systemd/user"
  service_path="$systemd_dir/dotfiles-sync.service"
  timer_path="$systemd_dir/dotfiles-sync.timer"

  rm -f "$service_path" "$timer_path"
  systemctl --user daemon-reload

  printf "Removed systemd user timer files.\n"
}

resolve_conflicts() {
  local branch
  branch="$(current_branch)"

  while has_conflicts; do
    local files
    files="$(git diff --name-only --diff-filter=U)"

    printf "Conflicts detected in:\n%s\n\n" "$files"

    for file in $files; do
      printf "---\nFile: %s\n" "$file"

      local tmp_remote tmp_stage2 tmp_stage3
      tmp_remote="$CACHE_DIR/remote.$$"
      tmp_stage2="$CACHE_DIR/stage2.$$"
      tmp_stage3="$CACHE_DIR/stage3.$$"

      git show "$PRIMARY_REMOTE/$branch:$file" >"$tmp_remote" 2>/dev/null || true
      git show :2:"$file" >"$tmp_stage2" 2>/dev/null || true
      git show :3:"$file" >"$tmp_stage3" 2>/dev/null || true

      local remote_is_stage2="false"
      if [[ -s "$tmp_remote" ]] && cmp -s "$tmp_remote" "$tmp_stage2"; then
        remote_is_stage2="true"
      fi

      local local_label="local" remote_label="remote"
      local local_stage="3" remote_stage="2"
      if [[ "$remote_is_stage2" == "false" ]]; then
        # If stage2 doesn't match remote, assume stage3 is remote
        if [[ -s "$tmp_remote" ]] && cmp -s "$tmp_remote" "$tmp_stage3"; then
          local_stage="2"
          remote_stage="3"
        fi
      fi

      local local_time remote_time
      local_time="$(git log -1 --format=%ct -- "$file" 2>/dev/null || echo 0)"
      remote_time="$(git log -1 --format=%ct "$PRIMARY_REMOTE/$branch" -- "$file" 2>/dev/null || echo 0)"

      local suggestion
      if [[ "$local_time" -ge "$remote_time" ]]; then
        suggestion="$local_label (newer)"
      else
        suggestion="$remote_label (newer)"
      fi

      local diff_text
      diff_text="$(git diff -- "$file" || true)"

      if ! summarize_with_ai "$file" "$diff_text"; then
        printf "%s\n" "$diff_text"
      fi

      printf "Suggested: %s\n" "$suggestion"
      printf "Choose [L]ocal, [R]emote, [E]dit, [S]kip: "
      read -r choice

      case "${choice,,}" in
        l)
          git show :"$local_stage":"$file" >"$file"
          git add "$file"
          ;;
        r)
          git show :"$remote_stage":"$file" >"$file"
          git add "$file"
          ;;
        e)
          ${EDITOR:-vi} "$file"
          git add "$file"
          ;;
        s)
          printf "Skipping %s for now.\n" "$file"
          ;;
        *)
          printf "Invalid choice.\n"
          ;;
      esac

      rm -f "$tmp_remote" "$tmp_stage2" "$tmp_stage3"
    done

    if has_conflicts; then
      printf "Conflicts remain. Continuing review.\n"
    else
      if rebase_in_progress; then
        git rebase --continue || true
      fi
    fi
  done
}

main() {
  local show_diff="false"
  local dry_run="false"
  if [[ "${1:-}" == "--show-diff" ]]; then
    show_diff="true"
    shift
  fi
  if [[ "${1:-}" == "--dry-run" ]]; then
    dry_run="true"
    shift
  fi
  if [[ "${1:-}" == "--install-launchd" ]]; then
    install_launchd
    exit 0
  fi
  if [[ "${1:-}" == "--remove-launchd" ]]; then
    remove_launchd
    exit 0
  fi
  if [[ "${1:-}" == "--install-systemd" ]]; then
    install_systemd_timer
    exit 0
  fi
  if [[ "${1:-}" == "--remove-systemd" ]]; then
    remove_systemd_timer
    exit 0
  fi

  load_env
  warn_missing_launchd_plist

  DOTFILES_DIR="${DOTFILES_DIR:-$HOME/dotfiles}"
  DOTFILES_DIR="$(expand_path "$DOTFILES_DIR")"

  if [[ ! -d "$DOTFILES_DIR" ]]; then
    log "DOTFILES_DIR not found: $DOTFILES_DIR"
    printf "Error: DOTFILES_DIR not found: %s\n" "$DOTFILES_DIR"
    exit 1
  fi

  if ! need_cmd git; then
    prompt_install "git" "Install git and re-run."
    exit 1
  fi

  if ! need_cmd gh; then
    prompt_install "gh" "brew install gh (macOS) | sudo pacman -S github-cli (Arch)"
  fi

  if [[ -z "${REMOTE_GITHUB_URL:-}" && -z "${REMOTE_BITBUCKET_URL:-}" ]]; then
    log "No remotes configured in .env"
    printf "Error: REMOTE_GITHUB_URL or REMOTE_BITBUCKET_URL must be set in .env\n"
    exit 1
  fi

  PRIMARY_REMOTE="${PRIMARY_REMOTE:-}"
  if [[ -z "$PRIMARY_REMOTE" ]]; then
    if [[ -n "${REMOTE_GITHUB_URL:-}" ]]; then
      PRIMARY_REMOTE="github"
    else
      PRIMARY_REMOTE="bitbucket"
    fi
  fi

  PUSH_TO_BITBUCKET="${PUSH_TO_BITBUCKET:-false}"
  NOTIFY_ON_CONFLICT="${NOTIFY_ON_CONFLICT:-true}"

  cd "$DOTFILES_DIR"

  if [[ ! -d .git ]]; then
    log "Initializing git repo in $DOTFILES_DIR"
    git init
    setup_remotes
    git add -A
    git commit -m "Initial commit ($(date '+%Y-%m-%d %H:%M')) on $(hostname -s)"
    if [[ -n "${REMOTE_GITHUB_URL:-}" ]]; then
      git push -u github "$(current_branch)"
    fi
    if [[ -n "${REMOTE_BITBUCKET_URL:-}" && "$PUSH_TO_BITBUCKET" == "true" ]]; then
      git push -u bitbucket "$(current_branch)"
    fi
    exit 0
  fi

  setup_remotes

  log "Fetching remotes"
  if [[ -n "${REMOTE_GITHUB_URL:-}" ]]; then
    git fetch github
  fi
  if [[ -n "${REMOTE_BITBUCKET_URL:-}" ]]; then
    git fetch bitbucket
  fi

  local branch
  branch="$(current_branch)"

  if [[ "$dry_run" == "true" ]]; then
    printf "Dry run: no pull, commit, or push will be performed.\n\n"
    printf "Status:\n"
    git status -sb
    printf "\nDiff summary (local changes):\n"
    git diff --stat
    printf "\nRemote comparison (local vs %s/%s):\n" "$PRIMARY_REMOTE" "$branch"
    git log --oneline --left-right --cherry-pick "$PRIMARY_REMOTE/$branch...HEAD" || true
    printf "\n"
    exit 0
  fi

  log "Pulling from $PRIMARY_REMOTE/$branch"
  local stashed="false"
  if stash_local_changes; then
    stashed="true"
  fi

  if ! git pull --rebase "$PRIMARY_REMOTE" "$branch"; then
    if has_conflicts; then
      log "Conflicts detected"
      if [[ "$NOTIFY_ON_CONFLICT" == "true" ]]; then
        notify_conflict "Conflicts need review. Click to open."
      fi
      if [[ "${1:-}" == "--review" ]]; then
        resolve_conflicts
      else
        printf "Conflicts detected. Run: %s --review\n" "$SCRIPT_PATH"
        exit 0
      fi
    else
      log "Pull failed"
      exit 1
    fi
  fi

  if [[ "$stashed" == "true" ]]; then
    pop_latest_sync_stash
  fi

  if [[ "${1:-}" == "--review" ]]; then
    if has_conflicts; then
      resolve_conflicts
    fi
  fi

  if [[ "$show_diff" == "true" ]]; then
    printf "Status:\n"
    git status -sb
    printf "\nDiff summary:\n"
    git diff --stat
    printf "\n"
  fi

  if git status --porcelain | grep -q .; then
    git add -A
    git commit -m "Sync ($(date '+%Y-%m-%d %H:%M')) on $(hostname -s)"
  else
    log "No changes to commit"
  fi

  if [[ -n "${REMOTE_GITHUB_URL:-}" ]]; then
    git push github "$branch"
  fi
  if [[ -n "${REMOTE_BITBUCKET_URL:-}" && "$PUSH_TO_BITBUCKET" == "true" ]]; then
    git push bitbucket "$branch"
  fi

  log "Sync complete"
}

main "$@"
