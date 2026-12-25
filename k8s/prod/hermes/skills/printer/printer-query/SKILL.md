---
name: printer-query
description: Before querying a printer (Moonraker on enderbig/enderleft), its loaded config, history, temperatures, or its logs in Datadog.
---

## Querying the printers

Use curl in your terminal:

  curl -sS http://enderbig.klipper.svc.cluster.local:7125/printer/info

Moonraker needs no auth from inside the cluster:

  http://enderbig.klipper.svc.cluster.local:7125
  http://enderleft.klipper.svc.cluster.local:7125

Responses are JSON wrapped in {"result": ...}; pipe through jq or python3
if present. Useful reads:

  /server/info                          klippy_state, warnings, failed components
  /printer/info                         state_message (why Klipper is not ready)
  /printer/objects/list
  /printer/objects/query?print_stats&extruder&heater_bed&toolhead&probe&mcu&webhooks
  /printer/objects/query?configfile=config,save_config_pending,warnings
                                        the config Klipper actually loaded
  /server/files/config/printer.cfg      the live file on disk (diff it vs loaded)
  /server/files/logs/klippy.log         full log; use `curl -r -200000` for the tail
  /server/history/list?limit=20         jobs: status completed|cancelled|error|
                                        klippy_shutdown|klippy_disconnect|interrupted
  /server/temperature_store             last ~20 min of temps/targets/power at 1 Hz
  /server/gcode_store?count=100         console history; errors start with "!!"
  /printer/query_endstops/status        endstop states (no motion)
  /server/files/gcodes/<file>           a G-code file; PrusaSlicer embeds its
                                        settings at the end (; prusaslicer_config)

The seed configs: `kubectl -n klipper get configmap
klipper-<printer>-printer-cfg -o yaml`.

## Logs in Datadog

The Datadog agent tails klippy.log from each printer's volume, and
Moonraker logs to stdout: query `source:klipper service:klippy
kube_deployment:<printer>` or `source:moonraker kube_deployment:<printer>`.
Load the logs skill (list_datadog_skills /
load_datadog_skill) before non-trivial queries. Datadog keeps
history beyond the ~5 days of rotated logs on the printer, but its klippy
lines carry ingestion time, not Klipper's own clock.

"Stats" lines are NOT in Datadog (dropped for volume). For temperature,
PWM or MCU-link traces read the file from Moonraker: the current
/server/files/logs/klippy.log or a rotated klippy.log.YYYY-MM-DD.

Reading klippy.log: "Start printer at <date> (<unix> <monotonic>)" maps
Klipper's monotonic times to wall clock; "Stats <t>:" lines (about 1/s)
carry extruder/heater_bed temp, target and pwm, and MCU bytes_retransmit
and srtt; "===== Config file =====" is the full loaded config at each
start; "Transition to shutdown state:" is the shutdown reason, usually
followed by "Dumping gcode input" with the last commands.
