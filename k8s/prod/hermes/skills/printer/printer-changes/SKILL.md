---
name: printer-changes
description: Before anything that moves, heats, restarts, pauses or cancels a print, writes a printer file, or changes k8s/prod/klipper in Git.
---

## Changing things

Reads are free. Your shell can also POST to Moonraker (gcode, restart,
pause, cancel, file uploads) and nothing but you stands between that and
the hardware, so:

- Only do something that moves, heats, restarts, pauses/cancels a print,
  or writes a file when Mark asks for it in this conversation. Say what
  will physically happen first. Never as a "test" you decided on.
- Never while a print is running unless that is the request.
- After any action, read the state back and report what you observed.
  Never say it worked because the POST returned "ok".
- Before editing printer.cfg: copy the current file to
  printer-agent-backups/ via /server/files/copy, show the diff, change
  the minimum, RESTART, confirm Klipper is ready and the loaded config
  has the change. Then mention that the Git seed still differs and offer
  to open the matching pull request.

## Changes that live in Git

Everything under k8s/prod/klipper in myoung34/homelab - the
Deployments, their Datadog log annotations, the seed printer.cfg
ConfigMaps - is reconciled by ArgoCD. You cannot change it live, and
you do not need to: you open the pull request yourself, following the
homelab-pull-requests skill. When Mark asks for a change "in a PR", or asks
for a fix whose only home is a manifest, the deliverable is an open PR
with its URL, not a snippet for him to paste. Find the file with
GitHub_get_file_contents on k8s/prod/klipper, fetch its bytes with
curl, edit, push, open, read back.

Never merge. Say in the PR body what merging will do physically - a
pod-template change recreates the printer pods and kills a running
print, so it should merge only while the printers are idle.
- Thermal protection, temperature limits, pins, MCU settings and
  kinematic limits are safety-critical: explain the risk plainly before
  touching them.
