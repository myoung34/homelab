# Hermes replaces kagent

> **Status: done (2026-12-25).** Shipped as #2761, #2762, #2765, #2779,
> #2780, #2782 and #2783. Routing ended up by Slack channel, not by
> delegation; see Decision 4. Where the sections below describe
> delegation, Decision 4 supersedes them.

## Intent

Run one assistant, not two. Hermes (`k8s/prod/hermes`, v1.0.8) already runs
as the Slack bot for watch jobs. kagent (`k8s/prod/kagent`) runs three more
agents behind its own Slack bridge, a patched runtime image, a Postgres
database and a UI. Mark wants a single Slack bot that keeps the roles kagent
has today (homelab, printer, general). It should use the small LFM model for
everyday questions and routing, hand heavier work to qwen, and be tuned
through skills and per-role prompts kept in git.

## Goals

- One Slack bot (`@hermes_agent`) for everything: chat, homelab, printer,
  watch jobs.
- Role agents with their own prompt, skills and model, reached through that
  one bot.
- LFM (`lfm2.5-24b:agent`, ollama-general, RTX 2070) answers and routes.
  qwen (`qwen4:agent`, ollama, R9700, 131k context) does homelab and printer
  work.
- Tools come through Aperture (web, GitHub, Calendar, Zapier) and Datadog's
  MCP server, same as today.
- Prompts, skills and model config live in git. The pod holds only state:
  sessions, memory and cron jobs.
- kagent removed completely: the chart, CRs, bridge, image, workflow,
  Renovate rules and references elsewhere in the repo.

## Non-goals

- A model router that picks a model without the agent's judgment. Hermes
  has none; LFM decides when to delegate.
- Vision or OCR of Slack images in v1 (see Decisions).
- New capabilities beyond what kagent's three agents do today.

## Anti-goals (failure even if it works)

- Two assistants running side by side for longer than the cutover.
- Prompts or skills edited by hand inside the pod. Git is the source.
- Cluster write access. kagent's tool server is read-only by RBAC
  (`readOnly` in `k8s/prod/kagent/kustomization.yaml`); Hermes must not get
  more.

## Constraints

- Hermes refuses models under 64k context (`agent/agent_init.py`
  `_enforce_minimum_context`). ollama-general is 64k after #2755. qwen is
  131k.
- Each GPU serves one model at a time with one request in flight
  (`OLLAMA_MAX_LOADED_MODELS=1`, `OLLAMA_NUM_PARALLEL=1`). LFM and qwen are on
  different cards, so the front agent and a qwen subagent run concurrently.
  Two qwen tasks queue.
- Hermes profiles each own a separate bot when they have platform tokens.
  Role profiles here get no Slack tokens, so only the default profile talks
  to Slack.
- `profile_routes` comes from the `advanced-delegation` plugin
  (NousResearch/hermes-official-plugins, MIT). It isn't bundled in the
  image; it installs per profile at runtime and needs Hermes >= 0.22.5.
- Aperture identifies callers by tailnet node (`tag:k8s`). The in-cluster
  `aperture` Service and EndpointSlice live in the `kagent` namespace today
  (`k8s/prod/kagent/tailscale.yaml`) and must move.
- Datadog's MCP server needs two headers (API key and app key), which is why
  it bypasses Aperture (`k8s/prod/kagent/mcp.yaml`). Keys are in Vault
  `secret/kagent` (same values as `secret/datadog`).
- The Hermes image has no `kubectl` or `talosctl`.

## Approaches

**A. One bot on LFM delegating to role profiles (`profile_routes`). Chosen.**
The default profile is the Slack bot on LFM with general tools. It delegates
to `homelab` and `printer` profiles on qwen, each with its own `SOUL.md`,
skills and tools. Trade-offs: LFM decides when to hand off and must brief the
subagent fully (the child doesn't see the Slack thread). It depends on an
add-on plugin. Roles share one pod, so separation is by toolset config, not
by process.

B. One agent with role skills and a fast/deep `model_map`. Simpler, but
there's no per-role prompt or memory, and every tool is available in every
conversation, so general loses its no-cluster-tools rule.

C. qwen as the main model, LFM for background work only. Best answers, but
every message goes to the bigger, slower model and LFM no longer routes.

Mark picked A: one Slack bot, LFM routing, qwen for heavier work, and
printer and homelab as real profiles.

## Design

### Agents

| Profile | Model | Talks to Slack | Tools | Prompt and skills |
|---|---|---|---|---|
| default (`@hermes_agent`) | LFM, ollama-general | yes | Every tool the roles need (terminal, file, code, Aperture web/Calendar/Zapier/GitHub, Datadog) plus cron and delegate_task. Its prompt delegates homelab and printer work instead of doing it. | general prompt, watch skills |
| `homelab` | qwen, ollama | no | terminal with `kubectl` and `talosctl` (read-only), Aperture GitHub, Datadog | from `homelab-agent-prompt.yaml`, homelab skills |
| `printer` | qwen, ollama | no | terminal with `kubectl` (read-only, klipper), Aperture GitHub (klipper PRs), Datadog | from `printer-agent-prompt.yaml`, printer skills |

The default profile sets `delegation.backend: profile_routes` with `homelab`
and `printer` as routes. Each route's description says when to use it.

### Configuration in git

Everything lives in `k8s/prod/hermes/`. Per-profile `config.yaml` and
`SOUL.md` are ConfigMaps mounted read-only at
`/opt/data/profiles/<name>/`, plus the default profile at `/opt/data/`. This
is the same subPath pattern as today's `hermes-config`, with
`_config_version` stamped to match the image.

Skills are directories in `k8s/prod/hermes/skills/<role>/<skill>/SKILL.md`,
delivered by kustomize ConfigMaps and wired through each profile's
`skills.external_dirs`. Third-party skills that kagent pins today
(superpowers, ponytail at `v5.4.0`) carry over only if a role needs them,
pinned the same way.

Hermes writes agent-created skills to its own skills dir on the PVC. Those
stay local until someone copies them into git.

### Plugin

An initContainer installs `advanced-delegation` into the default profile,
pinned to a commit of `NousResearch/hermes-official-plugins`, and enables it.
If the install fails, the pod still starts and delegate_task errors loudly
(the plugin fails closed by design).

### Models

- Default profile: `lfm2.5-24b:agent` at
  `http://ollama-general.ollama.svc.cluster.local:11434/v1`.
- homelab and printer: `qwen4:agent` at
  `http://ollama.ollama.svc.cluster.local:11434/v1`.
- Context compression (`auxiliary.compression`) runs on LFM. This replaces
  kagent's `qwen-summarizer` without loading qwen for a summary.

### Tools

- **Aperture:** an `mcp_servers.aperture` HTTP entry at
  `http://aperture.hermes.svc.cluster.local/v1/mcp`. The Service and
  EndpointSlice move from `kagent/tailscale.yaml` into `hermes`. Per-profile
  `tools` filters pick which Aperture tools each role sees, matching each
  kagent agent's `toolNames` list today.
- **Datadog:** an `mcp_servers.datadog` HTTP entry with `DD_API_KEY` and
  `DD_APPLICATION_KEY` headers via `${VAR}` substitution, from a new Vault
  key set synced into the hermes Secret.
- **Cluster:** a `hermes` ServiceAccount bound to a read-only ClusterRole
  copied from the rules kagent's tool server gets with `readOnly: true`
  (get/list/watch over pods, logs, events, nodes, workloads; no Secrets).
  The built-in `view` role isn't enough: it doesn't cover nodes. `kubectl` and
  `talosctl` binaries are copied in by an initContainer into a volume on
  PATH. The versions are pinned and Renovate-tracked. `talosctl` gets the
  existing `talos-secrets` read-only, as homelab-agent does today.
- **Tool search** stays on (the default), so MCP tool schemas load on demand
  instead of filling LFM's 64k window.

### Memory

The `agent-memory` CronJob (Obsidian `Marc/Agents/*.md` to a ConfigMap)
moves to the `hermes` namespace unchanged. Its notes change hourly, so they
can't go in the git-managed `SOUL.md`. Instead the ConfigMap is mounted
read-only and delivered as the `AGENTS.md` in each profile's working
directory, which Hermes loads at session start
(`user-guide/features/context-files.md`). Hermes's own memory
(`memories/MEMORY.md`, `USER.md`) stays per profile on the PVC.

### Cutover

1. Build the profiles, skills, tools and plugin in `hermes` while kagent
   still runs. Verify each role end to end from Slack.
2. Remove kagent in one PR: `k8s/prod/kagent/`, `images/kagent-adk/`,
   `.github/workflows/kagent-adk-image.yaml`, the Renovate kagent rules, and
   the references in `k8s/argo/`, `k8s/prod/immich/immich.yaml` and
   `terraform/talos/`. Archive `myoung34/kagent-slack-bridge`.
3. Out-of-git cleanup after a quiet period: the kagent Slack app, the Vault
   paths and roles (`secret/kagent*`, `secret/agent-memory` moves with the
   CronJob), and the kagent database on bigNASty.

## Left to the builder

- Exact role descriptions for `profile_routes`, and the Aperture tool lists
  per profile.
- Splitting the kagent prompt files into `SOUL.md` and skills. Standing
  identity and rules go in `SOUL.md`; procedures (diagnose a node, open a
  klipper PR, etc.) become skills.
- The kustomize layout for multi-file skill directories (one ConfigMap per
  skill or a generator per role).
- Whether the default profile needs any watch skills on day one.
- The config keys that turn off terminal and code execution for the
  default profile, and turn them on for homelab and printer (per-profile
  toolsets in `config.yaml`).
- How a delegated profile's terminal working directory is set, so its
  `AGENTS.md` loads.

## Decisions

1. Slack images: text only in v1. Hermes drops kagent's tesseract OCR
   (`images/kagent-adk`); revisit vision once the text setup is tuned.
2. kagent history: nothing to export. The kagent UI chat history and its
   database on bigNASty are dropped at cleanup.
3. Tools on the Slack bot (decided during implementation): Hermes gives a
   delegated subagent the parent's tools and never more (v1.0.8
   `agent/subagents/toolsets.py`), so the default profile holds the union
   of tools and its prompt does the routing. This drops the earlier
   anti-goal "general role reaching cluster tools". Cluster access stays
   read-only and merges stay manual.
4. Routing by Slack channel (decided after go-live, supersedes 3):
   delegation never fired. Live and in a local lab against the same models,
   neither LFM nor qwen called `delegate_task`; both ran the terminal
   themselves, and LFM miscounted nodes. A routing rule and a worked
   example at the top of the prompt didn't change that. So
   `gateway.profile_routes` sends `#homelab` to the homelab profile and
   `#printers` to the printer profile (both qwen); DMs and `#general` stay
   on the default profile (LFM). The Slack bot is back to general-agent's
   tools, restoring the anti-goal Decision 3 dropped, and the
   advanced-delegation plugin is gone (#2780).
5. Hermes's hosted Nous Portal connectors are off in every profile
   (`connections` toolset, `tools.connectors.enabled: false`). They
   answered a calendar question ahead of Aperture and asked to authorize
   Google through Nous (#2782).
6. kagent cleanup ran the same day, not after a quiet week (Mark's call):
   Vault paths, roles and policies; the bigNASty `kagent` database and
   role; the CRDs Helm left behind; the Talos namespace and
   `user.max_user_namespaces`; `myoung34/kagent-slack-bridge` archived.
