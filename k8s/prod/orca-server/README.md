# Orca Server

Connect to the homelab tailnet. Once the deployment is Ready, run these
commands against the homelab cluster:

```sh
kubectl -n orca-server exec -it deploy/orca-server -- orca-ide account add --agent codex
kubectl -n orca-server exec -it deploy/orca-server -- orca-ide pair --address orca-server.king-gila.ts.net
```

Paste the private pairing link into **Settings → Remote Orca Servers → Add
server** on the desktop client. For Orca Mobile, add `--mobile` to the pairing
command. Keep repositories under `/home/node` so their worktrees, account
settings, and Orca session history survive pod replacement.
