# Launchd Template + Missing Plist Warning Design

## Goal
Keep the repo safe for public release by anonymizing the launchd plist and avoid silent misconfiguration by warning users when the launchd job is not installed. Installation remains explicit via `--install-launchd`.

## Scope
- Repo template plist with placeholders.
- Script renders template only when explicitly requested.
- Script warns (stdout + macOS notification) when the user plist is missing.
- README updated to clarify template usage.

## Non-goals
- No automatic installation or background changes on normal runs.
- No changes to sync behavior or conflict handling.

## Proposed behavior
- `com.dotfiles.sync.plist` in repo contains tokens:
  - `__SCRIPT_PATH__`, `__SCRIPT_DIR__`, `__LOG_OUT__`, `__LOG_ERR__`
- On normal runs (macOS only):
  - If `~/Library/LaunchAgents/com.dotfiles.sync.plist` is missing, print a warning and send a notification.
- On `--install-launchd`:
  - Render template into `~/Library/LaunchAgents/com.dotfiles.sync.plist` with real values.
  - Load via `launchctl` as before.

## Data flow
1. `sync-dotfiles.sh` computes `SCRIPT_PATH` and `SCRIPT_DIR`.
2. Normal run:
   - Check for missing user plist.
   - Emit warning + notification.
3. `--install-launchd`:
   - Render template with substitutions and write user plist.
   - Load with `launchctl`.

## Error handling
- If the template file is missing, `--install-launchd` exits with a clear error.
- Notification is best-effort; falls back to `osascript` if `terminal-notifier` is missing.

## Testing
- Manual:
  - On macOS with no plist, run script and confirm warning + notification.
  - Run `--install-launchd` and confirm plist is rendered with real paths and job is loaded.
  - Ensure no warning after installation.

## Open questions
- None.
