#!/usr/bin/env bash
# Validate every node's Talos machine config exactly as this terraform root
# builds it: the talos provider renders each node's config from
# local.talos_version and the same config_patches (local.controlplane_patches /
# local.worker_patches), then `talosctl validate --strict` from that Talos
# release checks it.
#
# The provider renders, not `talosctl gen config`: the provider bundles its
# own pkg/machinery, which can lag local.talos_version. Talos 1.15's talosctl
# emits EtcdCAConfig/EtcdMemberConfig where provider 0.12 (machinery v1.14)
# still emits .cluster.etcd, so a talosctl render validates a config terraform
# never applies.
#
# Needs no Vault and no cluster. The secrets come from a throwaway
# talos_machine_secrets resource in local state, and Vault-backed locals are
# overridden with placeholders, so nothing real can end up in CI logs.
#
# Usage: terraform/talos/validate.sh   (terraform and curl on PATH)
set -euo pipefail

root=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cp "$root"/*.tf "$root"/.terraform.lock.hcl "$work/"
cp -r "$root/templates" "$work/"
# Override files replace blocks value-by-value: cut every path to Vault and
# every apply, so `terraform apply` below only renders.
cat >"$work/ci_override.tf" <<'EOF'
locals {
  machine_secrets      = merge(talos_machine_secrets.ci.machine_secrets, { secrets = merge(talos_machine_secrets.ci.machine_secrets.secrets, { machine_token = "ci-placeholder" }) }) # pragma: allowlist secret
  client_configuration = talos_machine_secrets.ci.client_configuration
  extensions           = { tailscale = { env = { TS_AUTHKEY = "ci-placeholder" } } } # pragma: allowlist secret
}
data "vault_generic_secret" "talos" { count = 0 }
resource "talos_machine_configuration_apply" "controlplane" { for_each = {} }
resource "talos_machine_configuration_apply" "worker" { for_each = {} }
EOF
cat >"$work/ci_render.tf" <<'EOF'
resource "talos_machine_secrets" "ci" {}
data "talos_machine_configuration" "ci" {
  for_each = merge(
    { for ip, p in local.controlplane_patches : "controlplane/${ip}" => { type = "controlplane", patches = p } },
    { for ip, p in local.worker_patches : "worker/${ip}" => { type = "worker", patches = p } },
  )
  cluster_name     = local.cluster_name
  cluster_endpoint = local.cluster_endpoint
  machine_type     = each.value.type
  machine_secrets  = local.machine_secrets
  talos_version    = local.talos_version
  config_patches   = each.value.patches
}
output "ci" {
  sensitive = true
  value = {
    talos_version = local.talos_version
    controlplane  = local.controlplane_patches
    worker        = local.worker_patches
    configs       = { for k, v in data.talos_machine_configuration.ci : k => v.machine_configuration }
  }
}
EOF

terraform -chdir="$work" init -backend=false -input=false >/dev/null
terraform -chdir="$work" apply -auto-approve -input=false -state="$work/tfstate" >/dev/null
terraform -chdir="$work" output -state="$work/tfstate" -json ci >"$work/patches.json"

talos_version=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["talos_version"])' "$work/patches.json")

talosctl=$work/talosctl
curl -fsSL -o "$talosctl" \
  "https://github.com/siderolabs/talos/releases/download/${talos_version}/talosctl-linux-amd64"
chmod +x "$talosctl"

# One directory per node holding its rendered config.
#
# Also fail when two patches set the same volume document (kind + name).
# Terraform provider 0.12.0 (machinery v1.14.0) drops
# provisioning.diskSelector/minSize when it merges them, and the rendered
# config can still pass validation below. Keep each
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
        with open(f"{out}/config.yaml", "w") as f:
            f.write(d["configs"][f"{role}/{node}"])
sys.exit(1 if dup else 0)
EOF

failed=0
for dir in "$work"/nodes/*/*; do
  role=$(basename "$(dirname "$dir")")
  node=$(basename "$dir")
  if out=$("$talosctl" validate --mode metal --strict -c "$dir/config.yaml" 2>&1); then
    echo "ok   $role $node"
  else
    echo "FAIL $role $node"; echo "$out" | sed 's/^/     /'; failed=1
  fi
done
echo "talos ${talos_version}"
exit "$failed"
