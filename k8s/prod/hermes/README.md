# Hermes Agent (github.com/NousResearch/hermes-agent)

The homelab's one assistant, behind one Slack bot (`@hermes_agent`).

| Where you post | Profile | Model | Tools |
|---|---|---|---|
| DMs, `#general` | default | LFM2.5-24B (ollama-general, RTX 2070) | web, Calendar, Zapier (Aperture), cron |
| `#homelab` | homelab | qwen4 (ollama, R9700) | read-only kubectl/talosctl, GitHub (Aperture), Datadog |
| `#printers` | printer | qwen4 | curl to Moonraker, read-only kubectl, GitHub (Aperture), Datadog |

Routing is `gateway.profile_routes` in `profiles/default/config.yaml`
(Slack channel ID -> profile). Hermes's model-judged delegation
(`delegate_task` with `profile_routes`) was tried first and dropped:
neither model used it.

## Layout

- `hermes.yaml`: Namespace, PVC `hermes-data` (`/opt/data`: sessions,
  memory, cron jobs; not re-pullable), Deployment (`gateway run`, one
  process serves every profile), read-only kubectl/talosctl image volumes.
- `profiles/<name>/{config.yaml,SOUL.md}`: each profile's config and
  prompt, mounted read-only. `_config_version` must match the image's
  `cli-config.yaml.example`; Renovate won't automerge Hermes bumps for that
  reason.
- `skills/<role>/<skill>/SKILL.md`: procedures each role profile loads on
  demand (`skills.external_dirs`).
- `vault.yaml`: one auth role `hermes` for `secret/hermes-slack` (Slack
  bot/app tokens, allowed users, home channel), `secret/datadog` (rendered
  as the role profiles' `.env`) and `secret/agent-memory`.
- `rbac.yaml`: read-only ClusterRole `hermes-read` and the Talos
  `os:reader` ServiceAccount.
- `aperture.yaml`: in-cluster name for Aperture on the tailnet.
- `agent-memory.yaml`: hourly copy of Mark's Obsidian `Marc/Agents/*.md`
  notes into a ConfigMap; the `shared` note is every profile's AGENTS.md.

## Setup outside git

- Vault: `nomad/restore-vault-acl.sh` (repo root) writes the `hermes`
  policy and role from `vault.yaml`; the KV values are set by hand.
- Slack app: Socket Mode (upstream `slack.md`); the bot must be invited to
  `#homelab` and `#printers`.
- Talos: `hermes` is in `allowedKubernetesNamespaces`
  (`terraform/talos/templates/controlplane.yaml.tmpl`).
