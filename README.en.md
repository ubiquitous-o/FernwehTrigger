# FernwehTrigger

[日本語](README.md) | English

Keeps the video pools of [Fernweh](https://github.com/ubiquitous-o/Fernweh) and [FernwehFrame](https://github.com/ubiquitous-o/FernwehFrame) fresh when GitHub's own cron does not.

Both projects refresh `videos.json` with a GitHub Actions workflow (`fetch-videos.yml`) on a `schedule` trigger, every 2 hours. Since 2026-08-27 GitHub creates only a fraction of those scheduled runs, hours late, and sometimes none at all ([community discussion #207346](https://github.com/orgs/community/discussions/207346)). Starting the same workflow by hand (`workflow_dispatch`) still works every time.

`trigger.sh` runs on an always-on machine (the frame's own computer) and does that by hand, but only when needed:

- Every 15 minutes it asks GitHub whether the workflow has run in the last 150 minutes, by any trigger.
- If it has, it does nothing.
- If it has not, it starts the workflow with `workflow_dispatch`.

The cron in each repository stays as it is. If GitHub's scheduler recovers, the script only ever looks and never starts anything, so nothing needs to be switched back.

## Requirements

- macOS (bash 3.2 and `curl`, both preinstalled) or Linux. No `gh`, `jq` or Python.
- A GitHub fine-grained personal access token.

## Setup

1. Clone this repository somewhere under your home folder. On macOS, not under `~/Documents` or `~/Desktop`: background jobs are not allowed to read those.

   ```bash
   git clone https://github.com/ubiquitous-o/FernwehTrigger.git ~/fernwehtrigger
   ```

2. Create the token on GitHub: Settings → Developer settings → Personal access tokens → Fine-grained tokens.
   - Repository access: only `Fernweh` and `FernwehFrame`
   - Permissions: Actions → Read and write (nothing else)

3. Put the token in a file only you can read:

   ```bash
   mkdir -p ~/.config/fernweh-trigger && chmod 700 ~/.config/fernweh-trigger
   ```

   ```bash
   pbpaste > ~/.config/fernweh-trigger/token && chmod 600 ~/.config/fernweh-trigger/token
   ```

   (`pbpaste` writes what you just copied. On Linux, paste the token into the file with an editor.)

4. Try it without starting anything:

   ```bash
   ~/fernwehtrigger/trigger.sh --dry-run
   ```

5. Install the 15-minute job:

   ```bash
   ~/fernwehtrigger/install.sh
   ```

   On macOS this registers a LaunchAgent (`com.fernweh.trigger`) for the logged-in user. On Linux it prints the line to add with `crontab -e`.

## Checking on it

```bash
~/fernwehtrigger/trigger.sh --status
```

prints, per repository, how many runs the last 24 hours had and how many of them GitHub's schedule started. A healthy cron is about 12. While that number stays near 0, this script is doing the work.

The log is `~/Library/Logs/fernweh-trigger.log` (it trims itself). Each check writes one line per repository:

| Line | Meaning |
|------|---------|
| `fresh (...), skip` | A run exists in the last 150 minutes. Nothing to do. |
| `stale, dispatched fetch-videos.yml (schedule runs in last 24h: N)` | No recent run, so the workflow was started. `N` shows whether the cron is back. |
| `dispatch FAILED: HTTP 401 ...` | The token expired or is wrong. Make a new one and replace the file. |
| `dispatch FAILED: HTTP 403 / 404 ...` | The token lacks `Actions: Read and write`, or does not cover that repository. |
| `read failed: ...` | GitHub could not be reached. Nothing is started; the next check tries again. |

## Settings

Environment variables, all optional. For the LaunchAgent, change the defaults at the top of `trigger.sh` instead (launchd does not read your shell profile).

| Variable | Default | |
|----------|---------|---|
| `FERNWEH_REPOS` | `ubiquitous-o/FernwehFrame ubiquitous-o/Fernweh` | Repositories to watch, space separated |
| `FERNWEH_WORKFLOW` | `fetch-videos.yml` | Workflow file name |
| `FERNWEH_REF` | `main` | Branch to run the workflow on |
| `FERNWEH_STALE_MIN` | `150` | Start the workflow when no run is younger than this. Longer than the cron's 120 minutes, so a working cron gets there first |
| `FERNWEH_TOKEN_FILE` | `~/.config/fernweh-trigger/token` | Token file (or set `GITHUB_TOKEN`) |
| `FERNWEH_LOG_FILE` | `~/Library/Logs/fernweh-trigger.log` | Log file |
| `FERNWEH_INTERVAL_SEC` | `900` | Read by `install.sh`: seconds between checks |

With the cron dead, the pool refreshes every 150 to 165 minutes (about 9 times a day). Lower `FERNWEH_STALE_MIN` for more.

## Updating and removing

```bash
git -C ~/fernwehtrigger pull
```

```bash
~/fernwehtrigger/uninstall.sh
```

`uninstall.sh` removes the LaunchAgent and leaves the token and the logs.
