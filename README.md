<p align="center"><img src="https://raw.githubusercontent.com/all-right-LLC/opush-action/main/.github/assets/opush-icon.png" width="96" height="96" alt="Opush"></p>

# Opush Notify

Send [Opush](https://opu.sh) push notifications to your iPhone, Apple Watch, Mac or Android phone from GitHub Actions. Get told when a deploy finishes or a build fails, show a live progress card while a long job runs, and report heartbeats from scheduled workflows.

It's a composite action that only uses `bash`, `curl` and `jq`, which every GitHub-hosted runner already has (Ubuntu, macOS and Windows). Nothing is installed or downloaded.

## Setup

1. Install Opush and copy your push URL (it looks like `https://opu.sh/YOUR_KEY`).
2. In your repository, go to **Settings › Secrets and variables › Actions** and add a secret named `OPUSH_KEY`. The value can be the whole push URL or just the key.
3. Add a step:

```yaml
- uses: all-right-LLC/opush-action@v1
  with:
    key: ${{ secrets.OPUSH_KEY }}
    title: Deploy finished
    body: api v2.3.0 is live
```

Tapping the notification opens the workflow run.

## Examples

### Notify when a deploy finishes

```yaml
jobs:
  deploy:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: ./deploy.sh
      - uses: all-right-LLC/opush-action@v1
        with:
          key: ${{ secrets.OPUSH_KEY }}
          title: 🚀 Deployed ${{ github.repository }}
          body: ${{ github.event.head_commit.message }}
          group: deploys
```

### Notify only on failure

Run the step only when something failed, and pass `status` so the action writes the title, body and level for you:

```yaml
      - if: failure()
        uses: all-right-LLC/opush-action@v1
        with:
          key: ${{ secrets.OPUSH_KEY }}
          status: ${{ job.status }}
```

You get a time-sensitive notification like:

```
❌ CI failed
acme/api · main · 1a2b3c4
Fix login redirect
by octocat
```

### Notify on every result

```yaml
      - if: always()
        uses: all-right-LLC/opush-action@v1
        with:
          key: ${{ secrets.OPUSH_KEY }}
          status: ${{ job.status }}
```

| `status` | Title | Level |
|---|---|---|
| `success` | ✅ *workflow* succeeded | `active` |
| `failure` | ❌ *workflow* failed | `timeSensitive` |
| `cancelled` | ⚪ *workflow* was cancelled | `passive` |

Any `title`, `body` or `level` you set yourself is used instead.

### Heartbeat for a scheduled workflow

Create a heartbeat monitor in Opush, save its check-in URL (or just the check ID) as a secret named `OPUSH_HEARTBEAT`, and report each run. If a run doesn't report in time, or reports a failure, Opush pushes to you.

```yaml
on:
  schedule:
    - cron: "0 3 * * *"

jobs:
  backup:
    runs-on: ubuntu-latest
    steps:
      - uses: all-right-LLC/opush-action@v1
        with:
          heartbeat: ${{ secrets.OPUSH_HEARTBEAT }}
          heartbeat-signal: start
      - run: ./scripts/backup.sh
      - if: success()
        uses: all-right-LLC/opush-action@v1
        with:
          heartbeat: ${{ secrets.OPUSH_HEARTBEAT }}
      - if: failure()
        uses: all-right-LLC/opush-action@v1
        with:
          heartbeat: ${{ secrets.OPUSH_HEARTBEAT }}
          heartbeat-signal: fail
          body: Backup failed in run ${{ github.run_id }}
```

A heartbeat doesn't need `key`. With `fail`, `body` is shown in the push (up to 1,000 characters).

GitHub runs scheduled workflows in UTC and often starts them late, so give the heartbeat a grace period of at least 30 minutes.

### Progress card across steps

Show a live card on the Lock Screen and in the Dynamic Island (or the status bar on Android) while the job runs. Use the same `id` for every step.

```yaml
    steps:
      - uses: all-right-LLC/opush-action@v1
        with:
          key: ${{ secrets.OPUSH_KEY }}
          live: start
          id: deploy-${{ github.run_id }}
          title: Deploy api
          progress-status: Building
          progress: 10
      - run: npm run build

      - uses: all-right-LLC/opush-action@v1
        with:
          key: ${{ secrets.OPUSH_KEY }}
          live: update
          id: deploy-${{ github.run_id }}
          progress-status: Testing
          progress: 50
      - run: npm test

      - if: always()
        uses: all-right-LLC/opush-action@v1
        with:
          key: ${{ secrets.OPUSH_KEY }}
          live: end
          id: deploy-${{ github.run_id }}
          status: ${{ job.status }}
```

On `end`, the card turns green when `status` is `success` and red otherwise. You can also set `state` yourself.

### Team channel

Push to everyone in an Opush team channel by using the channel's push URL as the key:

```yaml
      - uses: all-right-LLC/opush-action@v1
        with:
          key: ${{ secrets.OPUSH_CHANNEL_URL }} # https://opu.sh/c/CHANNEL_KEY
          status: ${{ job.status }}
```

### Enterprise server

Point the action at your own Opush server, including any path prefix:

```yaml
      - uses: all-right-LLC/opush-action@v1
        with:
          server: https://push.example.com/api
          key: ${{ secrets.OPUSH_KEY }}
          title: Nightly build passed
```

If `key` is a full push URL, the server is taken from that URL and `server` is ignored.

## Inputs

| Input | Description |
|---|---|
| `key` | Push key, push URL (`https://opu.sh/KEY`) or team channel URL (`https://opu.sh/c/KEY`). Keep it in a secret. Required unless you use `heartbeat`. |
| `server` | Server address. Default `https://opu.sh`. |
| `title` | Notification title. |
| `body` | Notification text. With `heartbeat`, the message saved with the check-in. |
| `markdown` | Body in Markdown. When set, `body` is ignored. |
| `level` | `active`, `timeSensitive`, `passive` or `critical`. |
| `group` | Groups notifications in Notification Center and the inbox. |
| `url` | Opened when you tap the notification. Default: this workflow run. `none` sends no link. |
| `sound` | Sound name, such as `chime` or `alarm`. |
| `id` | A later push with the same `id` replaces this one. Required for progress cards. |
| `icon` | Image URL shown as the notification icon. |
| `image` | Image URL attached to the notification. |
| `status` | Pass `${{ job.status }}` to fill in the title, body and level. |
| `live` | Progress card: `start`, `update` or `end`. |
| `progress` | Progress card bar, 0 to 100. |
| `progress-status` | Progress card status line. |
| `state` | Progress card state: `running`, `success` or `failed`. |
| `heartbeat` | Heartbeat check ID or check-in URL. When set, the action reports a heartbeat instead of sending a push. |
| `heartbeat-signal` | `ok` (default), `fail` or `start`. |

All parameters are described in the [Opush docs](https://opu.sh/docs/push/parameters).

## Outputs

| Output | Description |
|---|---|
| `response` | The server's raw response. JSON for pushes, `ok` for heartbeats. |

```yaml
      - id: push
        uses: all-right-LLC/opush-action@v1
        with:
          key: ${{ secrets.OPUSH_KEY }}
          body: Hello
      - run: echo "$RESPONSE" | jq .
        env:
          RESPONSE: ${{ steps.push.outputs.response }}
```

## Errors

If the server answers with an error, the step fails and the log shows the server's message, for example:

```
Error: Opush returned HTTP 400: failed to get device token: device key not found
```

If a notification must never fail your workflow, add `continue-on-error: true` to the step.

## Security

- Your key is masked in the logs. Still, always pass it through a secret.
- Text is sent as a JSON body built with `jq`, so commit messages and other untrusted text can't break the request.

## License

MIT © 2026 All Right LLC
