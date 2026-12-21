resource "datadog_monitor" "all_nomad_jobs_have_died" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "All nomad jobs have died @slack-ops"
  name                 = "All nomad jobs have died"
  new_group_delay      = 0
  no_data_timeframe    = 10
  notify_audit         = false
  notify_no_data       = true
  query                = "sum(last_5m):avg:nomad.nomad.job_status.running{*} <= 0"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical = "0"
  }
}

resource "datadog_monitor" "pod_restart_looping" {
  draft_status     = "published"
  evaluation_delay = 0
  include_tags     = true
  message          = "{{kube_namespace.name}}/{{kube_container_name.name}} restarted {{value}} times in the last hour.\n`kubectl get pods -n {{kube_namespace.name}}`, then `kubectl describe pod` / `kubectl logs --previous` on the looping one.\n@slack-ops"
  name             = "{{kube_namespace.name}}/{{kube_container_name.name}} is restart-looping"
  new_group_delay  = 0
  notify_audit     = false
  notify_no_data   = false
  # By container, not pod_name: every CronJob run and replaced pod was its own
  # group (7.6k series a week), and a looping pod that got replaced left its
  # group stuck in Alert. sum, so a replaced pod's count dropping out reads as
  # a negative change, not a restart.
  query                = "change(max(last_1h),last_1h):sum:kubernetes.containers.restarts{*} by {kube_namespace,kube_container_name} > 10"
  renotify_interval    = 720
  renotify_occurrences = 0
  require_full_window  = false
  tags                 = ["component:kubernetes", "team:homelab"]
  timeout_h            = 1
  type                 = "query alert"
  monitor_thresholds {
    critical = "10"
  }
}

# The cpu_saturated monitor carries @webhook-cpu-saturation-tainter in its
# message, which fires this webhook on every alert transition. The receiver in
# k8s/prod/descheduler/cpu-saturation-receiver.yaml parses the body, toggles
# the homelab/cpu-saturated=true:NoSchedule node taint, and the descheduler's
# RemovePodsViolatingNodeTaints evicts from tainted nodes every 5 minutes.
resource "datadog_webhook" "cpu_saturation_tainter" {
  name           = "cpu-saturation-tainter"
  url            = var.cpu_saturation_receiver_url
  custom_headers = jsonencode({ Authorization = "Bearer ${datadog_webhook_custom_variable.cpu_saturation_token.value}" })
  payload = jsonencode({
    ALERT_TRANSITION = "$ALERT_TRANSITION"
    EVENT_TITLE      = "$EVENT_TITLE"
    EVENT_MSG        = "$EVENT_MSG"
  })
}

# Bearer token for the webhook above. The resource schema marks `value`
# Sensitive, so the token stays out of plan output. The same token must exist
# at Vault kv secret/kagent/cpu-saturation-receiver (key: token) - that is
# what k8s/prod/descheduler/cpu-saturation-receiver.yaml serves to the
# receiver.
resource "datadog_webhook_custom_variable" "cpu_saturation_token" {
  name      = "cpu_saturation_token"
  value     = var.cpu_saturation_token
  is_secret = true
}

resource "datadog_monitor" "cpu_saturated" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "{{host.name}} 5-min load per core averaged {{value}} over 30m.\nOn the 4-core Pis this means runnable tasks are queuing: exec probes (4s timeouts) start failing and pods crash-loop. Check `talosctl -n <node> read /proc/pressure/cpu` and `kubectl top pods -A --sort-by=cpu` for the node.\n@slack-ops @webhook-cpu-saturation-tainter"
  name                 = "CPU saturated on {{host.name}}"
  new_group_delay      = 0
  notify_audit         = false
  notify_no_data       = false
  query                = "avg(last_30m):avg:system.load.norm.5{*} by {host} > 5"
  renotify_interval    = 720
  renotify_occurrences = 0
  require_full_window  = false
  tags                 = ["component:node", "team:homelab"]
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical          = "5"
    critical_recovery = "3"
  }
}

resource "datadog_monitor" "nas_space_low" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "NAS Space is approaching full  on {{host.name}} @sns-cloudwatch-alarm-topic-ops"
  name                 = "NAS Space is approaching full  on {{host.name}}"
  new_group_delay      = 0
  no_data_timeframe    = 10
  notify_audit         = false
  notify_no_data       = true
  query                = "avg(last_5m):avg:system.disk.free{host:bigNASty} < 1000000000000"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = true
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical          = "1e+12"
    critical_recovery = "1.5e+12"
    warning           = "2e+12"
    warning_recovery  = "3e+12"
  }
}

resource "datadog_monitor" "ups_is_discharging" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "@slack-ops\nSource: NAS agent SNMP check (loader: core) in nomad/datadog.hcl. No Data means that check broke."
  name                 = "UPS Is discharging"
  new_group_delay      = 0
  no_data_timeframe    = 10
  notify_audit         = false
  notify_no_data       = true
  query                = "avg(last_5m):avg:snmp.upsBatteryChargeValue{*} < 90"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical = "90"
  }
}

resource "datadog_monitor" "agent_not_reporting" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "{{host.name}} is not reporting to DD @slack-ops"
  name                 = "{{host.name}} is not reporting to DD"
  new_group_delay      = 300
  no_data_timeframe    = 30
  notify_audit         = false
  notify_no_data       = true
  query                = "\"datadog.agent.up\".over(\"*\").by(\"host\").last(2).count_by_status()"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  timeout_h            = 0
  type                 = "service check"
  monitor_thresholds {
    critical = "1"
    ok       = "1"
    warning  = "1"
  }
}

resource "datadog_monitor" "talos_logs_stopped_arriving_in_datadog" {
  draft_status           = "published"
  enable_logs_sample     = false
  evaluation_delay       = 0
  groupby_simple_monitor = false
  include_tags           = true
  message                = "No service:talos logs for 30m. The Talos -> fluent-bit (Nomad on bigNASty, nomad/fluentbit.hcl) -> Datadog pipeline is down, so log-based monitors (e.g. Pi 5 NIC stalling) are blind. Check `nomad job status fluent-bit`.\n@slack-ops"
  name                   = "Talos logs stopped arriving in Datadog"
  new_group_delay        = 0
  notify_audit           = false
  notify_no_data         = false
  query                  = "logs(\"service:talos\").index(\"*\").rollup(\"count\").last(\"30m\") < 1"
  renotify_interval      = 240
  renotify_occurrences   = 0
  require_full_window    = false
  tags                   = ["component:logging", "component:talos", "team:homelab"]
  timeout_h              = 0
  type                   = "log alert"
  monitor_thresholds {
    critical = "1"
  }
}

resource "datadog_monitor" "a_unifi_os_update_has_occurred" {
  draft_status           = "published"
  enable_logs_sample     = false
  evaluation_delay       = 0
  groupby_simple_monitor = false
  include_tags           = false
  message                = "A Unifi OS update has occurred \n\n @slack-ops"
  name                   = "A Unifi OS update has occurred"
  new_group_delay        = 0
  notify_audit           = false
  on_missing_data        = "default"
  query                  = "logs(\"service:unifi \"https://fw-download.ubnt.com/\"").index(\"*\").rollup(\"count\").last(\"5m\") > 0"
  renotify_interval      = 0
  renotify_occurrences   = 0
  require_full_window    = false
  timeout_h              = 0
  type                   = "log alert"
  monitor_thresholds {
    critical = "0"
  }
}

resource "datadog_monitor" "error_log_spike" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = false
  message              = "Watchdog found an error-log pattern anomaly on {{log_source}} ({{service}}).\n@slack-ops"
  name                 = "A spike in error logs was detected on {{log_source}}"
  new_group_delay      = 0
  notify_audit         = false
  on_missing_data      = "default"
  query                = "events(\"source:watchdog tags:\"story_category:logs\" tags:\"story_type:logs_pattern_anomaly\"").rollup(\"count\").by(\"story_key,env,service,log_source\").last(\"30m\") > 0"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  timeout_h            = 0
  type                 = "event-v2 alert"
  monitor_thresholds {
    critical = "0"
  }
}

resource "datadog_monitor" "pi_5_nic_stalling" {
  draft_status           = "published"
  enable_logs_sample     = true
  evaluation_delay       = 0
  groupby_simple_monitor = false
  include_tags           = true
  message                = "{{@talos_node.name}} logged macb TX stall / NIC error lines in 15m ({{value}}; each kernel line arrives twice, via the kernel and service log streams).\nThe homelab#2455 mitigation (no TSO/GSO/SG on the macb NIC, BQL limit_min 65536) may be missing or not enough. Check `talosctl -n {{@talos_node.name}} get ethernetstatus` and terraform/talos/templates/pi5-nic.yaml.tmpl. Longhorn rebuild loops and the homelab/io-pressure taint usually follow.\n@slack-ops"
  name                   = "Pi 5 NIC stalling"
  new_group_delay        = 0
  notify_audit           = false
  notify_no_data         = false
  # fluent-bit renames Talos' msg to message, so match the text, not @msg.
  query                = "logs(\"service:talos (\"TX stall detected\" OR \"NETDEV WATCHDOG\" OR \"end0: Link is Down\")\").index(\"*\").rollup(\"count\").by(\"@talos_node\").last(\"15m\") > 0"
  renotify_interval    = 120
  renotify_occurrences = 0
  require_full_window  = false
  tags                 = ["component:talos", "hw:pi5", "team:homelab"]
  timeout_h            = 0
  type                 = "log alert"
  monitor_thresholds {
    critical = "0"
  }
}

resource "datadog_monitor" "ups_is_on_battery" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "bigNASty's UPS reports status {{ups_status.name}} (OL = on line; OB = on battery, LB = low battery). Runtime left: {{value}}s.\nSource: NAS agent SNMP check (loader: core) in nomad/datadog.hcl. Companion to the charge monitor 62515638, which only fires once charge drops below 90.\n@slack-ops"
  name                 = "UPS is on battery"
  new_group_delay      = 0
  no_data_timeframe    = 10
  notify_audit         = false
  notify_no_data       = true
  query                = "avg(last_5m):avg:snmp.upsStatus{*} != 0"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical = "1"
  }
}

resource "datadog_monitor" "argocd_app_unhealthy" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "ArgoCD app {{name.name}} has been {{health_status.name}} for 30m.\n`kubectl get application -n argocd {{name.name}} -o jsonpath='{.status.health}{.status.conditions}'`. Unknown with `context deadline exceeded` on a CRD means the application-controller is CPU-starved (see the CPU saturated monitor).\nmax across hosts on purpose: the argocd check runs on every node agent, so sum would count each app ~10x.\n@slack-ops"
  name                 = "ArgoCD app {{name.name}} is {{health_status.name}}"
  new_group_delay      = 0
  notify_audit         = false
  notify_no_data       = false
  query                = "max(last_30m):max:argocd.app_health_status{name}{app_namespace:argocd} > 0"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  tags                 = ["component:argocd", "team:homelab"]
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical = "0"
  }
}

resource "datadog_monitor" "unifi_controller_version_changed" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = false
  message              = "Unifi controller version changed on {{host.name}}.\n\n@slack-ops"
  name                 = "Unifi controller version changed"
  new_group_delay      = 0
  notify_audit         = false
  on_missing_data      = "default"
  query                = "logs(\"service:unifi ubnt-dpi-util \"version changed\"").index(\"*\").rollup(\"count\").last(\"5m\") > 0"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  timeout_h            = 0
  type                 = "log alert"
  monitor_thresholds {
    critical = "0"
  }
}

resource "datadog_monitor" "synology_dsm_signed_in" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = false
  message              = "Synology DSM signed-in event on {{host.name}}.\n\n@slack-ops"
  name                 = "Synology DSM signed-in event"
  new_group_delay      = 0
  notify_audit         = false
  on_missing_data      = "default"
  query                = "logs(\"service:synology \"signed in to [DSM] successfully\"").index(\"*\").rollup(\"count\").last(\"5m\") > 0"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  timeout_h            = 0
  type                 = "log alert"
  monitor_thresholds {
    critical = "0"
  }
}

resource "datadog_monitor" "longhorn_volume_degraded" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "Longhorn volume {{volume.name}} on {{host.name}} is degraded ({{value}}% of replicas healthy).\n`longhorn volume {{volume.name}}` from a node with the Longhorn CLI, or check the Longhorn UI.\n@slack-ops"
  name                 = "Longhorn volume degraded"
  new_group_delay      = 0
  notify_audit         = false
  notify_no_data       = false
  query                = "avg(last_5m):avg:longhorn.volume.replica_healthy_ratio{*} by {volume} < 1"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  tags                 = ["component:longhorn", "team:homelab"]
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical = "0"
  }
}

resource "datadog_monitor" "node_not_ready" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "Node {{@node.name}} has been NotReady for 10m.\n`kubectl get node {{@node.name}}` and `kubectl describe node {{@node.name}}`.\n@slack-ops"
  name                 = "Node {{@node.name}} is NotReady"
  new_group_delay      = 0
  notify_audit         = false
  notify_no_data       = false
  query                = "avg(last_10m):avg:kubernetes.state.node{nodename}{*} < 1"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  tags                 = ["component:kubernetes", "team:homelab"]
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical = "0"
  }
}

resource "datadog_monitor" "pod_crashlooping" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "{{kube_container_name.name}} in {{kube_namespace.name}} is crash-looping ({{value}} restarts in 5m).\n`kubectl get pods -n {{kube_namespace.name}}` and `kubectl logs --previous -n {{kube_namespace.name}} {{kube_pod_name.name}}`.\n@slack-ops"
  name                 = "Pod {{kube_pod_name.name}} is crash-looping"
  new_group_delay      = 0
  notify_audit         = false
  notify_no_data       = false
  query                = "avg(last_5m):avg:kubernetes.containers.restarts{*} by {kube_namespace,kube_container_name} > 3"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  tags                 = ["component:kubernetes", "team:homelab"]
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical = "0"
  }
}

resource "datadog_monitor" "cert_manager_not_ready" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "cert-manager CertificateRequest {{name.name}} in {{namespace.name}} is not Ready.\n`kubectl get certificaterequest -n {{namespace.name}}` and `kubectl describe certificaterequest -n {{namespace.name}} {{name.name}}`.\n@slack-ops"
  name                 = "cert-manager CertificateRequest not Ready"
  new_group_delay      = 0
  notify_audit         = false
  notify_no_data       = false
  query                = "avg(last_5m):avg:cert_manager_certificate_requests_not_ready{*} by {name,namespace} > 0"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  tags                 = ["component:cert-manager", "team:homelab"]
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical = "0"
  }
}

resource "datadog_monitor" "longhorn_disk_usage_high" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "Longhorn disk usage on {{host.name}} is {{value}}% (threshold 90%).\n`kubectl get nodes.longhorn.io {{host.name}}` and check the Longhorn UI.\n@slack-ops"
  name                 = "Longhorn disk usage high"
  new_group_delay      = 0
  notify_audit         = false
  notify_no_data       = false
  query                = "avg(last_5m):avg:longhorn.disk.usage{*} by {host} > 90"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  tags                 = ["component:longhorn", "team:homelab"]
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical          = "90"
    critical_recovery = "85"
  }
}

resource "datadog_monitor" "all_nomad_jobs_have_died_renamed" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "All nomad jobs have died @slack-ops"
  name                 = "All nomad jobs have died (duplicate guard)"
  new_group_delay      = 0
  no_data_timeframe    = 10
  notify_audit         = false
  notify_no_data       = true
  query                = "sum(last_5m):avg:nomad.nomad.job_status.running{*} <= 0"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical = "0"
  }
}
