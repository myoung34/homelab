# Hermes Replaces kagent Implementation Plan

> **Status: done (2026-12-25).** Tasks 1-6 and 8 shipped as planned. Task 7
> (delegation via `profile_routes`) shipped in #2765/#2779 but was replaced
> by Slack channel routing in #2780: neither model delegated. See spec
> Decision 4.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One Slack bot (`@hermes_agent`) on LFM that delegates homelab and printer work to qwen-backed Hermes profiles, after which kagent is deleted from the repo and the cluster.

**Architecture:** Everything lives in `k8s/prod/hermes/`. Profiles (`default`, `homelab`, `printer`) are `config.yaml` + `SOUL.md` ConfigMaps mounted read-only into `/opt/data` and `/opt/data/profiles/<name>/`. Skills are ConfigMaps mounted as `skills.external_dirs`. The `advanced-delegation` plugin (`profile_routes`) lets the default profile hand tasks to the role profiles. Cluster access is read-only via a ServiceAccount, with `kubectl`/`talosctl` from image volumes.

**Tech Stack:** Kubernetes manifests + kustomize, ArgoCD, Vault Secrets Operator, Hermes Agent v1.0.8, Ollama, Talos (terraform).

**Spec:** `docs/superpowers/specs/2026-12-22-hermes-replaces-kagent-design.md`

## Global Constraints

- GitOps only (`AGENTS.md`): every change is a file edit shipped as a PR. Never `kubectl apply/patch/edit/scale` or restart by hand. The operator merges, because the merge is the deploy.
- Tests are `pre-commit run -a` plus `kubectl kustomize k8s/prod/<app>` renders (`AGENTS.md`, "HOW"). Live checks after merge are read-only (`get`, `logs`, `exec` of read-only commands).
- Hermes image `nousresearch/hermes-agent:v1.0.8`; config files carry `_config_version: 60`.
- Hermes rejects context under 64,000 tokens. LFM is `lfm2.5-24b:agent` at `http://ollama-general.ollama.svc.cluster.local:11434/v1` (64k). qwen is `qwen4:agent` at `http://ollama.ollama.svc.cluster.local:11434/v1` (131k).
- `advanced-delegation` from `NousResearch/hermes-official-plugins` at commit `4ee5f2e99f354acd93753763439c268fa40af808`.
- `kubectl` image `registry.k8s.io/kubectl:v1.37.4` (cluster is v1.37.4). `talosctl` image `ghcr.io/siderolabs/talosctl:v1.14.5` (same pin as `k8s/prod/kagent/homelab-agent.yaml`).
- Cluster RBAC is read-only. The rules are copied verbatim from the live `kagent-tools-read-role` ClusterRole, with no Secrets and no write verbs.
- Slack images are text only in v1 (no OCR, no vision model).
- Secrets only via `vault.yaml` (VaultStaticSecret + VaultAuth). No literals; `detect-secrets` must pass.

## Review Focus

1. Role profiles connecting to Slack: the Slack tokens are in the pod env, so a role profile could open a second Socket Mode connection and split events. Expect role profiles to stay off Slack. Pinned by `platforms.slack.enabled: false` (Task 5/6) and a log check (Task 7).
2. The default profile doing homelab or printer work itself on LFM. It holds the tools (subagents inherit the parent's toolsets; spec Decision 3). Expect it to delegate. Checked in Task 7's live check.
3. Delegation when the plugin isn't installed or the ref vanished: expect a loud `delegate_task` error, never a silent same-model run. Checked in Task 7.
4. Two qwen tasks at once: qwen serves one request at a time, so expect the second to queue, not fail. Checked in Task 7 by sending two homelab questions back to back.
5. `AGENTS.md` (Obsidian notes) not loading in gateway sessions: expect each profile to quote a fact from the `shared` note. Checked in Task 7.

---

## File Structure

```
k8s/prod/hermes/
  kustomization.yaml      resources + configMapGenerators (profiles, skills)
  hermes.yaml             Namespace, PVC, SA, Deployment (existing; grows mounts/initContainer)
  vault.yaml              one VaultAuth `hermes`; VSS hermes-slack, hermes-datadog, hermes-agent-memory
  rbac.yaml               ClusterRole/Binding hermes-read (read-only), talos.dev ServiceAccount
  aperture.yaml           aperture Service + EndpointSlice (copy of kagent/tailscale.yaml's)
  agent-memory.yaml       CronJob + Role/Binding (copy of kagent/agent-memory.yaml, ns hermes)
  profiles/default/config.yaml, SOUL.md
  profiles/homelab/config.yaml, SOUL.md
  profiles/printer/config.yaml, SOUL.md
  skills/homelab/<skill>/SKILL.md
  skills/printer/<skill>/SKILL.md
terraform/talos/templates/controlplane.yaml.tmpl   allowedKubernetesNamespaces
renovate.json                                       talosctl/kubectl/plugin-ref pins
```

PR boundaries: Task 1 = PR A (Talos). Tasks 2-3 = PR B (plumbing). Tasks 4-7 = PR C (profiles). Task 8 = PR D (removal). Each PR merges only after the previous one's live checks pass.

---

### Task 1: Talos allows the hermes namespace

**Files:**
- Modify: `terraform/talos/templates/controlplane.yaml.tmpl:28-32`

**Interfaces:**
- Produces: `talos.dev/v1alpha1 ServiceAccount` objects in namespace `hermes` get a Talos API secret (used by Task 3).

- [ ] **Step 1: Failing check.** Run `grep -A4 allowedKubernetesNamespaces terraform/talos/templates/controlplane.yaml.tmpl`. Expected: `argocd`, `kagent`, no `hermes`.
- [ ] **Step 2: Add `- hermes`** to `allowedKubernetesNamespaces`, keeping `kagent` until Task 8. Update the comment above `os:reader` to name hermes's homelab profile as well.
- [ ] **Step 3: Validate.** Run `terraform/talos/validate.sh`. Expected: passes for every rendered config.
- [ ] **Step 4: Commit and open PR A.** `git commit -m "talos: allow hermes namespace Talos API access"`. The PR body states the operator applies it per `terraform/talos/AGENTS.md` "Apply without state" (dry-run diff shows only this list change, no reboot).
- [ ] **Step 5: After operator apply.** Run `talosctl -n <a controlplane> get machineconfig -o yaml | grep -A4 allowedKubernetesNamespaces`. Expected: includes `hermes`.

### Task 2: Shared plumbing — Vault, Aperture, agent-memory

**Files:**
- Modify: `k8s/prod/hermes/vault.yaml` (replace `hermes-slack` VaultAuth with `hermes`)
- Create: `k8s/prod/hermes/aperture.yaml`, `k8s/prod/hermes/agent-memory.yaml`
- Modify: `k8s/prod/hermes/kustomization.yaml`, `k8s/prod/hermes/hermes.yaml` (Deployment envFrom, reloader annotation)

**Interfaces:**
- Produces: Secret `hermes-slack` (unchanged keys), Secret `hermes-datadog` (keys `DD_API_KEY`, `DD_APPLICATION_KEY` from Vault `secret/datadog`), Secret `agent-memory` (MinIO key, Vault `secret/agent-memory`), ConfigMap `agent-memory` in ns hermes (key `shared` and one key per note), Service `aperture.hermes.svc.cluster.local:80`.

- [ ] **Step 1: Failing check.** Run `kubectl kustomize k8s/prod/hermes | yq 'select(.kind=="Service" and .metadata.name=="aperture") | .metadata.name'`. Expected: empty.
- [ ] **Step 2: vault.yaml.** One `VaultAuth` named `hermes` (role `hermes`, serviceAccount `default`). Three VSS (`hermes-slack` path `hermes-slack`, `hermes-datadog` path `datadog`, `agent-memory` path `agent-memory`), all with `vaultAuthRef: hermes`.
- [ ] **Step 3: aperture.yaml.** Copy the `aperture` Service + EndpointSlice documents from `k8s/prod/kagent/tailscale.yaml` verbatim, with the comment, minus the namespace (kustomize sets `hermes`).
- [ ] **Step 4: agent-memory.yaml.** Copy `k8s/prod/kagent/agent-memory.yaml` verbatim with ns `hermes`. Keep its SA name `agent-memory`, but its VSS now comes from Step 2, so drop the copied VaultAuth/VSS if any.
- [ ] **Step 5: Deployment.** Add `secretRef: hermes-datadog` to `envFrom`, and `hermes-datadog` to the `secret.reloader.stakater.com/reload` value (comma list).
- [ ] **Step 6: Render check passes.** Run `kubectl kustomize k8s/prod/hermes | yq 'select(.kind=="VaultAuth") | .metadata.name'`. Expected: exactly `hermes`. Run the Step 1 command. Expected: `aperture`. Run `pre-commit run -a`. Expected: all Passed.
- [ ] **Step 7: Restore-script check.** Run `nomad/restore-vault-acl.sh` against a copy of `k8s/prod/hermes` with a stub `vault` on PATH, as done for #2752. Expected output: `policy write hermes` with `secret/data/{hermes-slack,datadog,agent-memory}` and `write auth/kubernetes/role/hermes ... bound_service_account_namespaces=hermes`.
- [ ] **Step 8: Commit.** `git commit -m "hermes: one Vault role, Datadog creds, Aperture service, agent-memory"`

### Task 3: Read-only cluster tools

**Files:**
- Create: `k8s/prod/hermes/rbac.yaml`
- Modify: `k8s/prod/hermes/hermes.yaml` (SA token, image volumes, PATH, TALOSCONFIG), `renovate.json`

**Interfaces:**
- Consumes: Task 1's Talos namespace allowance.
- Produces: inside the pod, `/opt/tools/kubectl/kubectl` and `/opt/talosctl/talosctl` on PATH, `TALOSCONFIG=/var/run/secrets/talos.dev/config`, and SA `hermes` with read-only cluster access.

- [ ] **Step 1: Failing check.** Run `kubectl kustomize k8s/prod/hermes | yq 'select(.kind=="ClusterRoleBinding") | .subjects[0].name'`. Expected: empty.
- [ ] **Step 2: rbac.yaml.** ClusterRole `hermes-read` with rules copied verbatim from `kubectl get clusterrole kagent-tools-read-role -o yaml`, plus a ClusterRoleBinding to SA `hermes` in ns `hermes`. Add a `talos.dev/v1alpha1 ServiceAccount` `hermes-talos` with `roles: [os:reader]` (copy of `k8s/prod/kagent/talos.yaml`).
- [ ] **Step 3: Deployment.**
  - `automountServiceAccountToken: true`.
  - Image volumes `kubectl` (`registry.k8s.io/kubectl:v1.37.4`) and `talosctl` (`ghcr.io/siderolabs/talosctl:v1.14.5`), mounted read-only at `/opt/tools/kubectl` and `/opt/talosctl`.
  - Secret volume `hermes-talos` (optional: true) at `/var/run/secrets/talos.dev`.
  - Env `TALOSCONFIG=/var/run/secrets/talos.dev/config`, and `PATH` prepended with both tool dirs.
- [ ] **Step 4: renovate.json.** Add `"/^k8s/prod/hermes/hermes\\.yaml$/"` to the Talos-pins regex manager's `managerFilePatterns`. Add a regex manager matching `registry\\.k8s\\.io/kubectl:(?<currentValue>v[^\\s"]+)` in that file (datasource `docker`, depName `registry.k8s.io/kubectl`).
- [ ] **Step 5: Render check passes.** Run the Step 1 command. Expected: `hermes`. Run `kubectl kustomize k8s/prod/hermes | yq 'select(.kind=="ClusterRole") | .rules[].verbs[]' | sort -u`. Expected: only `get`, `list`, `watch`. Run `pre-commit run -a` and `renovate-config-validator --strict renovate.json` (via `mise exec`). Expected: pass.
- [ ] **Step 6: Commit and open PR B (Tasks 2-3).** `git commit -m "hermes: read-only kubectl and talosctl"`. The PR body lists the operator's Vault step: `vault policy write hermes` + `vault write auth/kubernetes/role/hermes …` (exact commands from Task 2 Step 7's output), before merge.
- [ ] **Step 7: After merge, live checks.** Each must hold:
  - `kubectl -n hermes get vaultstaticsecret` shows all three Ready.
  - `kubectl -n hermes exec deploy/hermes -- kubectl get nodes` lists nodes.
  - `… -- kubectl auth can-i delete pods -A` prints `no`.
  - `… -- kubectl get secrets -A` is Forbidden.
  - `… -- talosctl -n <a node IP> version` prints server versions.
  - `kubectl -n hermes get configmap agent-memory` exists after the CronJob's first run.

### Task 4: Default profile (the Slack bot) on LFM

**Files:**
- Create: `k8s/prod/hermes/profiles/default/config.yaml`, `k8s/prod/hermes/profiles/default/SOUL.md`
- Modify: `k8s/prod/hermes/hermes.yaml` (delete inline `hermes-config` ConfigMap; mount generated ones), `k8s/prod/hermes/kustomization.yaml`

**Interfaces:**
- Consumes: Secret `hermes-datadog`, Service `aperture`, ConfigMap `agent-memory` (Task 2).
- Produces: ConfigMap `hermes-profile-default` (keys `config.yaml`, `SOUL.md`) via `configMapGenerator` with `disableNameSuffixHash: true` (the reloader annotation does the rollout). Mount convention for Tasks 5-6: `/opt/data/profiles/<name>/{config.yaml,SOUL.md}` via subPath from `hermes-profile-<name>`. Context dir `/opt/hermes-context` holding `AGENTS.md` = agent-memory key `shared`.

- [ ] **Step 1: Failing check.** Run `kubectl kustomize k8s/prod/hermes | yq 'select(.metadata.name=="hermes-profile-default") | .data["config.yaml"]' | yq '.agent.disabled_toolsets'`. Expected: null.
- [ ] **Step 2: config.yaml.**
  - `_config_version: 60`.
  - `model`: LFM (the existing custom-provider block).
  - `auxiliary.compression`: the same LFM endpoint and model.
  - `terminal.cwd: /opt/hermes-context`.
  - `agent.disabled_toolsets: [terminal, code_execution, file, browser, computer_use, image_gen, tts, vision]`.
  - `mcp_servers.aperture`: `url: http://aperture.hermes.svc.cluster.local/v1/mcp`, with `tools.include` = exactly general-agent's list today (`aperture_web_search`, `aperture_web_fetch`, the 9 `GoogleCalendar_*` and 17 `Zapier_*` names in `k8s/prod/kagent/general-agent.yaml`).
  - No delegation block yet (Task 7).
- [ ] **Step 3: SOUL.md.** general-agent's `systemMessage` with two changes. Drop the `bash` and tesseract bullets, since the default profile has no terminal and is text only. Add one line: homelab/cluster/GitHub/Datadog work and anything about the printers goes to a subagent (wording finalized in Task 7).
- [ ] **Step 4: Mounts.** Replace the inline `hermes-config` ConfigMap and its mount with `hermes-profile-default` subPath mounts at `/opt/data/config.yaml` and `/opt/data/SOUL.md`. Mount ConfigMap `agent-memory` item `shared` → path `AGENTS.md` at `/opt/hermes-context`. Annotation `configmap.reloader.stakater.com/reload: hermes-profile-default,hermes-profile-homelab,hermes-profile-printer`.
- [ ] **Step 5: Render check passes.** Rerun Step 1. Expected: the 8 toolsets. Run `pre-commit run -a`. Expected: pass.
- [ ] **Step 6: Commit.** `git commit -m "hermes: default profile from git, general-agent's tools and prompt"`

### Task 5: homelab profile on qwen

**Files:**
- Create: `k8s/prod/hermes/profiles/homelab/config.yaml`, `k8s/prod/hermes/profiles/homelab/SOUL.md`, `k8s/prod/hermes/skills/homelab/homelab-pull-requests/SKILL.md`, `k8s/prod/hermes/skills/homelab/homelab-repo-files/SKILL.md`
- Modify: `k8s/prod/hermes/kustomization.yaml`, `k8s/prod/hermes/hermes.yaml`

**Interfaces:**
- Consumes: Task 3 tools and Task 4 mount convention.
- Produces: profile `homelab` (in `hermes profile list`). Skills ConfigMap `hermes-skills-homelab` mounted with `items` mapping key `<skill>` → `<skill>/SKILL.md` at `/opt/hermes-skills/homelab`.

- [ ] **Step 1: Failing check.** Run `kubectl -n hermes exec deploy/hermes -- hermes profile list` (read-only). Expected: no `homelab`.
- [ ] **Step 2: config.yaml.**
  - `_config_version: 60`.
  - `model`: qwen (custom provider, qwen URL).
  - `auxiliary.compression`: LFM.
  - `terminal.cwd: /opt/hermes-context`.
  - `platforms: {slack: {enabled: false}, api_server: {enabled: false}}`.
  - `agent.disabled_toolsets: [browser, computer_use, image_gen, tts, vision]`.
  - `skills.external_dirs: [/opt/hermes-skills/homelab]`.
  - `mcp_servers.aperture`: `tools.include` = homelab-agent's Aperture list today (`aperture_web_search`, `aperture_web_fetch`, the 20 `GitHub_*`/`GitHubActions_*` names in `k8s/prod/kagent/homelab-agent.yaml:430-455`).
  - `mcp_servers.datadog`: `url: https://mcp.datadoghq.com/v1/mcp`, headers `DD_API_KEY: ${DD_API_KEY}` and `DD_APPLICATION_KEY: ${DD_APPLICATION_KEY}`, with `tools.include` = homelab-agent's 5 Datadog tools.
- [ ] **Step 3: SOUL.md and skills.**
  - SOUL.md is `homelab-agent-prompt.yaml` key `homelab` sections "The estate you operate", "The apps…", "Conventions…", "Hard-won specifics…", plus a line that the cluster tools are `kubectl` and `talosctl` (read-only).
  - `homelab-pull-requests/SKILL.md` gets the "Pull requests" section plus the `github` key.
  - `homelab-repo-files/SKILL.md` gets "Reading and editing files in a repo".
  - Each SKILL.md opens with frontmatter `name` and `description` (when to load it).
- [ ] **Step 4: Mounts.** Add `hermes-profile-homelab` subPaths at `/opt/data/profiles/homelab/{config.yaml,SOUL.md}`, and the skills volume.
- [ ] **Step 5: Render check.** Run `kubectl kustomize k8s/prod/hermes | yq 'select(.metadata.name=="hermes-profile-homelab") | .data["config.yaml"]' | yq '.platforms.slack.enabled'`. Expected: `false`. Run `pre-commit run -a`. Expected: pass.
- [ ] **Step 6: Commit.** `git commit -m "hermes: homelab profile on qwen with homelab-agent's prompt and tools"`

### Task 6: printer profile on qwen

**Files:**
- Create: `k8s/prod/hermes/profiles/printer/config.yaml`, `k8s/prod/hermes/profiles/printer/SOUL.md`, `k8s/prod/hermes/skills/printer/printer-query/SKILL.md`, `k8s/prod/hermes/skills/printer/printer-changes/SKILL.md`
- Modify: `k8s/prod/hermes/kustomization.yaml`, `k8s/prod/hermes/hermes.yaml`

**Interfaces:**
- Consumes/Produces: same shapes as Task 5, with the name `printer`.

- [ ] **Step 1: Failing check.** Same as Task 5 Step 1 for `printer`.
- [ ] **Step 2: config.yaml.** Same as Task 5 with these differences:
  - Aperture `tools.include` = printer-agent's list (`k8s/prod/kagent/printer-agent.yaml:87-100`).
  - Datadog `tools.include` = `search_datadog_logs`, `analyze_datadog_logs`, `list_datadog_skills`, `load_datadog_skill`.
  - `skills.external_dirs: [/opt/hermes-skills/printer]`.
- [ ] **Step 3: SOUL.md and skills.**
  - SOUL.md is `printer-agent-prompt.yaml` key `printers` sections "The printers", "How they run", "Known facts and history".
  - `printer-query/SKILL.md` gets "Querying the printers" + "Logs in Datadog".
  - `printer-changes/SKILL.md` gets "Changing things" + "Changes that live in Git".
- [ ] **Step 4: Mounts.** As in Task 5.
- [ ] **Step 5: Render check.** As in Task 5, for `printer`.
- [ ] **Step 6: Commit.** `git commit -m "hermes: printer profile on qwen with printer-agent's prompt and tools"`

### Task 7: Delegation via profile_routes

**Files:**
- Modify: `k8s/prod/hermes/hermes.yaml` (initContainer), `k8s/prod/hermes/profiles/default/config.yaml`, `k8s/prod/hermes/profiles/default/SOUL.md`, `renovate.json`

**Interfaces:**
- Consumes: profiles `homelab` and `printer` (Tasks 5-6).
- Produces: `delegate_task` with a `profile` enum `[homelab, printer]` on the default profile.

- [ ] **Step 1: Failing check.** Run `kubectl -n hermes exec deploy/hermes -- hermes plugins list` (read-only). Expected: no `advanced-delegation`.
- [ ] **Step 2: initContainer `install-plugins`.**
  - Image: the same `nousresearch/hermes-agent:v1.0.8`.
  - `runAsUser`/`runAsGroup` 10000, `HERMES_HOME=/opt/data`, the data volume mounted.
  - Command: `/opt/hermes/.venv/bin/hermes plugins install NousResearch/hermes-official-plugins#advanced-delegation --ref 4ee5f2e99f354acd93753763439c268fa40af808 --enable --yes-deps --force`.
  - On failure, log and exit 0 so the pod still starts (the plugin fails closed).
- [ ] **Step 3: Default config.** Add `delegation.backend: profile_routes` and `delegation.backends.profile_routes.profiles`:
  - `homelab`: "The Talos cluster, k8s/prod apps, Nomad/Synology, ArgoCD, Vault, GitHub PRs on myoung34/homelab, Datadog logs and metrics."
  - `printer`: "The 3D printers (klipper/Moonraker), their logs, and klipper config PRs."
  - No `default` route.
- [ ] **Step 4: SOUL.md.** Replace Task 4's placeholder line with: for those topics, delegate with a complete brief (the question, every constraint Mark gave, and what he already tried), because the subagent can't see the Slack thread.
- [ ] **Step 5: renovate.json.** Add a regex manager for `--ref (?<currentDigest>[0-9a-f]{40})` in `k8s/prod/hermes/hermes.yaml`, depName `NousResearch/hermes-official-plugins`, datasource `git-refs`, currentValue `main`.
- [ ] **Step 6: Render and lint.** Run `pre-commit run -a` and `renovate-config-validator --strict renovate.json`. Expected: pass.
- [ ] **Step 7: Commit and open PR C (Tasks 4-7).** `git commit -m "hermes: delegate homelab and printer work via profile_routes"`
- [ ] **Step 8: After merge, live checks (Review Focus 1-5).**
  - `hermes profile list` shows `default`, `homelab`, `printer`.
  - `hermes plugins list` shows `advanced-delegation` enabled.
  - `gateway.log` shows exactly one `slack connected` and one Socket Mode connection.
  - Slack DM `what nodes are NotReady?` produces a `route` with profile `homelab` and model `qwen4:agent` in `agent.log`, and a correct answer.
  - Slack DM `what's on my calendar tomorrow?` answers without delegating.
  - Slack DM `what nodes are NotReady?` shows a `delegate_task` to `homelab` in `agent.log`, and no kubectl call from the default profile.
  - Two homelab questions sent back to back both answer (the second queues).
  - Each profile, asked one-shot to quote a fact from the shared note, does so (`hermes -p homelab chat -Q -q "<question>"` via `kubectl exec`, read-only).

### Task 8: Remove kagent

**Files:**
- Delete: `k8s/prod/kagent/`, `images/kagent-adk/`, `.github/workflows/kagent-adk-image.yaml`
- Modify:
  - `renovate.json`: lines 45, 63-72, 194 (kagent rules), and line 217 (drop the kagent file pattern).
  - `terraform/talos/templates/controlplane.yaml.tmpl`: remove `- kagent`; the comment names hermes.
  - `terraform/talos/templates/install-disk-and-hostname.yaml.tmpl:80`: its comment justifies `user.max_user_namespaces` with kagent's bwrap. Keep the value, reword the comment to "no current user; was kagent's srt/bubblewrap, safe to drop at the next Talos change".
  - `terraform/talos/AGENTS.md:170`: replace the pin path with `k8s/prod/hermes/hermes.yaml`.
  - `k8s/argo/configmap.yaml:23`, `k8s/argo/kustomization.yaml:91`, `k8s/argo/appset.yaml:29`, `k8s/prod/immich/immich.yaml:56`: comment-only references. Reword each to drop kagent, or keep it as history if the sentence explains a still-valid setting.

- [ ] **Step 1: Failing check.** Run `git grep -il kagent -- . ':!docs'`. Expected: many hits.
- [ ] **Step 2: Delete and edit** per the file list.
- [ ] **Step 3: Check passes.** Rerun Step 1. Expected: no hits, or only deliberate history comments listed in the PR body. Run `pre-commit run -a`, `terraform/talos/validate.sh` and `renovate-config-validator --strict renovate.json`. Expected: pass.
- [ ] **Step 4: Commit and open PR D.** `git commit -m "kagent: remove; Hermes replaces it"`. The PR body lists the operator steps:
  1. After merge, Argo prunes the kagent namespace.
  2. Apply the Talos change per `terraform/talos/AGENTS.md`.
  3. After a quiet week: delete the kagent Slack app, the Vault paths/roles `kagent`, `kagent-slack`, `agent-memory` role (the path stays, now read by `hermes`), and the kagent database on bigNASty.
  4. Archive `myoung34/kagent-slack-bridge`.
- [ ] **Step 5: After merge, live checks.**
  - `kubectl get ns kagent` returns NotFound.
  - `kubectl get crd | grep kagent` is empty. If CRDs remain, the PR notes them for the operator.
  - The Slack bot still answers.
