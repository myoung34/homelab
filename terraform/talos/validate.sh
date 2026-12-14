#!/usr/bin/env bash
# Validate every node's Talos machine config exactly as this terraform root
# would build it: the same config_patches (local.controlplane_patches /
# local.worker_patches), generated for local.talos_version, then checked by
# `talosctl validate --strict` from that same Talos release.
#
# Needs no Vault and no cluster. The secrets bundle is generated fresh and
# thrown away, and Vault-backed locals are overridden with placeholders, so
# nothing real can end up in CI logs.
#
# Usage: terraform/talos/validate.sh   (terraform and curl on PATH)
set -euo pipefail

root=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cp "$root"/*.tf "$work/"
cp -r "$root/templates" "$work/"
# Override files replace locals value-by-value, cutting the only paths from
# the patches to data.vault_generic_secret.
cat >"$work/ci_override.tf" <<'EOF'
locals {
  machine_secrets = { secrets = { machine_token = "ci-placeholder" } } # pragma: allowlist secret
  extensions      = { tailscale = { env = { TS_AUTHKEY = "ci-placeholder" } } } # pragma: allowlist secret
}
EOF

terraform -chdir="$work" init -backend=false -input=false >/dev/null
# One line (console reads stdin per line); base64 so console's HCL string
# quoting can't touch the JSON.
echo 'base64encode(jsonencode({talos_version = local.talos_version, kubernetes_version = local.kubernetes_version, controlplane = local.controlplane_patches, worker = local.worker_patches}))' |
  terraform -chdir="$work" console | tr -d '"' | base64 -d >"$work/patches.json"

read -r talos_version kubernetes_version < <(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
print(d["talos_version"], d["kubernetes_version"])' "$work/patches.json")

talosctl=$work/talosctl
curl -fsSL -o "$talosctl" \
  "https://github.com/siderolabs/talos/releases/download/${talos_version}/talosctl-linux-amd64"
chmod +x "$talosctl"
"$talosctl" gen secrets -o "$work/secrets.yaml" >/dev/null

# One directory per node, one file per patch, in terraform's order.
#
# Also fail when two patches set the same volume document (kind + name).
# talosctl below merges them correctly, but terraform provider 0.12.0
# (machinery v1.14.0) drops provisioning.diskSelector/minSize when it merges
# them, so the config validates here and is rejected at apply. Keep each
# volume document in one patch. Other kinds (KubeNodeConfig) merge fine.
python3 - "$work" <<'EOF'
import json, os, re, sys
work = sys.argv[1]
d = json.load(open(f"{work}/patches.json"))
dup = False
for role in ("controlplane", "worker"):
    for node, patches in d[role].items():
        out = f"{work}/nodes/{role}/{node}"
        os.makedirs(out)
        seen = {}
        for i, patch in enumerate(patches):
            for doc in re.split(r"(?m)^---\s*$", patch):
                kind = re.search(r"(?m)^kind: (\S+)", doc)
                if not kind or not kind.group(1).endswith("VolumeConfig"):
                    continue
                name = re.search(r"(?m)^name: (\S+)", doc)
                key = (kind.group(1), name.group(1) if name else "")
                if seen.get(key, i) != i:
                    print(f"FAIL {role} {node}: {key[0]}/{key[1]} is set in patches {seen[key]} and {i}")
                    dup = True
                seen[key] = i
            with open(f"{out}/{i:02d}.yaml", "w") as f:
                f.write(patch)
sys.exit(1 if dup else 0)
EOF

failed=0
for dir in "$work"/nodes/*/*; do
  role=$(basename "$(dirname "$dir")")
  node=$(basename "$dir")
  args=()
  for patch in "$dir"/*.yaml; do args+=(--config-patch "@$patch"); done
  # stderr only (stdout to /dev/null): the reason a patch was rejected.
  if ! out=$("$talosctl" gen config prod https://192.168.1.254:6443 \
    --with-secrets "$work/secrets.yaml" \
    --talos-version "$talos_version" \
    --kubernetes-version "$kubernetes_version" \
    --output-types "$role" "${args[@]}" \
    -o "$dir/config.yaml" 2>&1 >/dev/null); then
    echo "FAIL $role $node: talosctl gen config rejected the patches"
    echo "$out" | sed 's/^/     /'; failed=1; continue
  fi
  if out=$("$talosctl" validate --mode metal --strict -c "$dir/config.yaml" 2>&1); then
    echo "ok   $role $node"
  else
    echo "FAIL $role $node"; echo "$out" | sed 's/^/     /'; failed=1
  fi
done
echo "talos ${talos_version}, kubernetes ${kubernetes_version}"
exit "$failed"
