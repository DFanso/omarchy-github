# GitHub — Omarchy shell plugin

A bar widget for the [Omarchy](https://omarchy.org/) shell: GitHub icon with your open PR count and unread notifications, and a panel on click.

- **Bar:** GitHub icon with `15 · 3` = open PRs · unread notifications, red dot when anything is unread
- **Left-click:** panel with
  - contribution heatmap (last 53 weeks, theme accent colors, hover a day for its count), year total, current and best streak
  - your open PRs with CI state (passed / failed / pending) and review decision
  - PRs waiting on your review
  - notifications (click opens and marks read, "Mark all read")
- **Right-click:** cycle the bar reading (PRs · unread → PRs → unread → icon only)
- **Middle-click:** open github.com/notifications
- **Panel keys:** `r` refresh, `m` mark all read, `Enter` opens the inbox, `Esc` closes
- **Desktop alerts:** new GitHub notifications, and your PR's CI flipping to passed or failed (click the alert to open it)

Data comes from your logged-in `gh` CLI (`gh auth status`) via `github.sh`, polled every 2 minutes and on panel open. Only `https://github.com/...` links are opened; all fetched text is length-limited and rendered as plain text.

## Install

```bash
omarchy plugin add https://github.com/DFanso/omarchy-github --enable
```

Or place it manually and enable:

```bash
git clone https://github.com/DFanso/omarchy-github ~/.config/omarchy/plugins/dfanso.github
omarchy plugin enable dfanso.github --section right
```

If you symlink a working copy into the plugins directory, code edits may not hot-reload; run `omarchy restart shell` after changing code.

## Settings

| Key                  | Values                                   | Default |
|----------------------|------------------------------------------|---------|
| `show`               | `both`, `prs`, `notifications`, `icon`   | `both`  |
| `intervalSec`        | 60–3600                                  | `120`   |
| `listLimit`          | 1–20 rows per section                    | `5`     |
| `alertNotifications` | `true` / `false`                         | `true`  |
| `alertCi`            | `true` / `false`                         | `true`  |

## Tests

```bash
node tests/model.test.js
```
