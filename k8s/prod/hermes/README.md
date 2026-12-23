# Hermes Agent (github.com/NousResearch/hermes-agent)

Always-on watcher bot for estate sales nearby, flight prices on upcoming
trips, and retail sales on watch-listed items. Hermes brings the pieces
this estate otherwise wires by hand: a built-in cron scheduler with
`--deliver` targets, persistent memory/skills, and a Slack gateway
(Socket Mode - dials out, no ingress).

## What runs

- One Deployment, one replica, `gateway run`.
- Image `nousresearch/hermes-agent:v1.0.8` (multi-arch amd64/arm64).
- Model: LFM2.5-24B on ollama-general (cluster41, RTX 2070 SUPER) - the
  same model general-agent uses, via Hermes' `custom` OpenAI-compatible
  provider pointed at the in-cluster Ollama Service.
- State: Longhorn PVC `hermes-data` at `/opt/data` (sessions, memories,
  skills, cron definitions). Not re-pullable - this is the data.
- Secrets: Vault KV v2 path `hermes-slack`
  (`SLACK_BOT_TOKEN`, `SLACK_APP_TOKEN`, `SLACK_ALLOWED_USERS`,
  `SLACK_HOME_CHANNEL`), same pattern as kagent.

## Before it does anything useful

1. Vault: create the `hermes-slack` policy and k8s auth role (from the
   repo root, `nomad/restore-vault-acl.sh` writes both from `vault.yaml`)
   and write the four keys at KV path `hermes-slack`. The pod won't start until that
   Secret exists. `SLACK_HOME_CHANNEL` is a channel ID (`C...`); cron
   jobs with `--deliver slack` post there. The Slack app itself: follow
   upstream `slack.md` (Socket Mode, xapp- token).
2. The tailscale Ingress exposes the gateway API server (8642) at
   `hermes.<tailnet-name>.ts.net` for probing; Slack needs no ingress.
3. Watch jobs are Hermes cron entries (`hermes cron add ... --deliver`),
   created inside the pod or via the gateway - not Argo CronWorkflows.
