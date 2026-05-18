# Sentinel

Lightweight HTTP endpoint monitor with push notifications via [ntfy.sh](https://ntfy.sh).

Periodically queries a target URL and sends a push notification when the response payload diverges from the expected baseline. Useful for tracking promotional widgets, feature flag rollouts, and any JSON endpoint whose payload changes over time.

## How it works

A GitHub Actions cron job runs `scripts/watch.py` on a schedule. The script issues a batch of parallel requests against `TARGET_URL`, compares each response's `text` field to `EXPECTED_TEXT`, and pushes a notification to `NTFY_TOPIC` when:

- One or more responses diverge from the expected text (potential payload change)
- All requests fail (target appears down)
- More than half the requests fail (degraded connectivity)

## Configuration

Three repository secrets:

| Secret | Description |
| --- | --- |
| `TARGET_URL` | Endpoint to monitor (JSON response with a `text` field) |
| `EXPECTED_TEXT` | Baseline `text` value — anything else is flagged as anomaly |
| `NTFY_TOPIC` | ntfy.sh topic to push alerts to |

Schedule and batch size are tuned in `.github/workflows/watch.yml`:

- `cron`: how often the check fires
- `SPINS`: how many requests per check
- `WORKERS`: concurrency

## Local run

```sh
pip install pynacl
TARGET_URL=... EXPECTED_TEXT=... NTFY_TOPIC=... python scripts/watch.py
```
