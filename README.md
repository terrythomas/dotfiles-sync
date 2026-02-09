# Dotfiles Sync

Simple, fire-and-forget sync for `~/dotfiles` across multiple machines using GitHub (and optionally Bitbucket), with guided conflict resolution and optional AI explanations.

## What this does

- Syncs `~/dotfiles` to GitHub daily (and Bitbucket if configured).
- Pulls from a primary remote, pushes to one or two remotes.
- On conflicts, sends a system notification; clicking opens Terminal and guides you through choices.
- Uses Codex CLI (if installed) to explain diffs in plain English; falls back to diff preview.

## Files

- `sync-dotfiles.sh` — main sync script
- `.env.example` — config template (copy to `.env`)
- `com.dotfiles.sync.plist` — macOS launchd template (anonymized paths)
- `.gitignore` — basic ignores for OS/editor/cache artifacts

## Setup (macOS)

### 1) Install dependencies

Required:
- `git`
- `gh` (GitHub CLI)

Optional (better notifications):
- `terminal-notifier`

Install examples:

```bash
brew install gh terminal-notifier
```

### 2) Create the repo(s)

- Create a private GitHub repo for dotfiles.
- (Optional) Create a Bitbucket repo if you want dual-sync.

### 3) Configure the script

Copy the example config:

```bash
cp .env.example .env
```

Edit `.env` and set:
- `REMOTE_GITHUB_URL`
- `REMOTE_BITBUCKET_URL` (optional)
- `PRIMARY_REMOTE`
- `PUSH_TO_BITBUCKET` (true on work laptop, false elsewhere)

### 4) Authenticate GitHub CLI

```bash
gh auth login
```

### 5) Run once manually

```bash
./sync-dotfiles.sh
```

This will initialize `~/dotfiles` as a git repo (if not already) and do the first push. Commit messages include a timestamp and the machine hostname.

### 6) Enable daily login sync (launchd)

Preferred (auto-generates correct paths):

```bash
./sync-dotfiles.sh --install-launchd
```

Remove launchd schedule:

```bash
./sync-dotfiles.sh --remove-launchd
```

Or manual (edit placeholders if you copy the template):

```bash
mkdir -p ~/Library/LaunchAgents
cp /Users/terry/code/dotfiles-sync/com.dotfiles.sync.plist ~/Library/LaunchAgents/
launchctl load ~/Library/LaunchAgents/com.dotfiles.sync.plist
```

Note: the repo plist is a template with placeholders. The recommended way is:

```bash
./sync-dotfiles.sh --install-launchd
```

Logs:
- `~/dotfiles-sync.launchd.out.log`
- `~/dotfiles-sync.launchd.err.log`

## Setup (Arch Linux / systemd)

### 1) Install dependencies

Required:
- `git`
- `github-cli` (gh)

Optional (notifications):
- `libnotify` (for `notify-send`)

Install example:

```bash
sudo pacman -S git github-cli libnotify
```

### 2) Configure and run once

Same steps as macOS:

```bash
cp .env.example .env
./sync-dotfiles.sh
```

### 3) Enable daily login sync (systemd user timer)

```bash
./sync-dotfiles.sh --install-systemd
```

Remove systemd schedule:

```bash
./sync-dotfiles.sh --remove-systemd
```

## Conflict workflow

- If a conflict happens, you get a system notification.
- Click it and a Terminal window opens in review mode.
- For each conflicted file, the script:
  - Shows an AI summary (if Codex is installed), or a diff preview.
  - Suggests local vs remote based on timestamps.
  - Lets you pick Local / Remote / Edit.
 - AI tool preference: Codex CLI first, then RovoDev (if configured), otherwise diff preview.

The script will auto-stash local uncommitted changes before pulling, then re-apply them afterward.

## Notes

- The script pulls only from `PRIMARY_REMOTE` to avoid diverging histories.
- Bitbucket pushes are optional and per-machine.
- AI summaries are best-effort: Codex must be installed. If not, the script falls back to a diff preview.

## Dry run

Preview changes without pulling, committing, or pushing:

```bash
./sync-dotfiles.sh --dry-run
```

## Diff preview

Show status and a diff summary before committing:

```bash
./sync-dotfiles.sh --show-diff
```
