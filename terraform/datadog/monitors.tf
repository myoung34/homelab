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
  message          = "{{kube_namespace.name}}/{{kube_container_name.name}} spent {{value}} of the last 120 min in CrashLoopBackOff.\n`kubectl get pods -n {{kube_namespace.name}}`, then `kubectl describe pod` / `kubectl logs --previous` on the looping one.\n@slack-ops"
  name             = "{{kube_namespace.name}}/{{kube_container_name.name}} is stuck crash-looping"
  new_group_delay  = 0
  notify_audit     = false
  # Minutes in CrashLoopBackOff over 2h, not restart counts: during rollouts
  # the restart counter is reported under two kube_service tags and summed
  # double, and one-off restarts (node reboots) aren't a stuck app. The metric
  # only reports while waiting, so on_missing_data resolves on recovery.
  # Native sidecars (init containers) aren't covered by this metric.
  query                = "sum(last_2h):max:kubernetes_state.container.status_report.count.waiting{reason:crashloopbackoff} by {kube_namespace,kube_container_name}.rollup(max, 60) >= 30"
  renotify_interval    = 720
  renotify_occurrences = 0
  require_full_window  = false
  tags                 = ["component:kubernetes", "team:homelab"]
  on_missing_data      = "resolve"
  type                 = "query alert"
  monitor_thresholds {
    critical = "30"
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
  query                  = "logs(\"service:unifi \\\"https://fw-download.ubnt.com/\\\"\").index(\"*\").rollup(\"count\").last(\"5m\") > 0"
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
  query                = "events(\"source:watchdog tags:\\\"story_category:logs\\\" tags:\\\"story_type:logs_pattern_anomaly\\\"\").rollup(\"count\").by(\"story_key,env,service,log_source\").last(\"30m\") > 0"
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
  name                   = "{{@talos_node.name}} Pi 5 NIC stalling"
  new_group_delay        = 0
  notify_audit           = false
  on_missing_data        = "default"
  query                  = "logs(\"service:talos (\\\"TX stall detected\\\" OR \\\"NETDEV WATCHDOG\\\" OR \\\"end0: Link is Down\\\")\").index(\"*\").rollup(\"count\").by(\"@talos_node\").last(\"15m\") > 0"
  renotify_interval      = 0
  renotify_occurrences   = 0
  require_full_window    = false
  timeout_h              = 0
  type                   = "log alert"
  monitor_thresholds {
    critical = "0"
  }
}

resource "datadog_monitor" "a_unifi_device_update_has_occurred" {
  draft_status           = "published"
  enable_logs_sample     = true
  evaluation_delay       = 0
  groupby_simple_monitor = false
  include_tags           = false
  message                = "A unifi device update has occurred\n\n @slack-ops"
  name                   = "A unifi device update has occurred"
  new_group_delay        = 0
  notify_audit           = false
  on_missing_data        = "default"
  query                  = "logs(\"service:unifi ubnt-dpi-util \\\"version changed\\\"\").index(\"*\").rollup(\"count\").last(\"5m\") > 0"
  renotify_interval      = 0
  renotify_occurrences   = 0
  require_full_window    = false
  timeout_h              = 0
  type                   = "log alert"
  monitor_thresholds {
    critical = "0"
  }
}

resource "datadog_monitor" "a_security_signal_has_been_generated" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "@slack-ops"
  name                 = "A security signal has been generated"
  new_group_delay      = 0
  notify_audit         = false
  notify_no_data       = false
  query                = "events(\"type:log_detection source:cloudtrail\").rollup(\"count\").last(\"5m\") > 0"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  timeout_h            = 0
  type                 = "event-v2 alert"
  monitor_thresholds {
    critical = "0"
  }
}

resource "datadog_monitor" "nas_container_stopped" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "A container on the NAS has stopped @slack-ops"
  name                 = "A container on the NAS has stopped"
  new_group_delay      = 0
  no_data_timeframe    = 10
  notify_audit         = false
  notify_no_data       = true
  query                = "avg(last_5m):avg:docker.containers.running{host:bigNASty} < avg(last_5m):avg:docker.containers.running{host:bigNASty}"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical = "0"
  }
}

resource "datadog_monitor" "k8s_deployment_unavailable" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "{{kube_deployment.name}} has {{value}} unavailable replicas @slack-ops"
  name                 = "{{kube_deployment.name}} has unavailable replicas"
  new_group_delay      = 0
  notify_audit         = false
  notify_no_data       = false
  query                = "avg(last_5m):avg:kubernetes_state.deployment.unavailable_replicas{*} by {kube_deployment} > 0"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical = "0"
  }
}

resource "datadog_monitor" "k8s_node_not_ready" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "{{kube_node.name}} is not Ready @slack-ops"
  name                 = "{{kube_node.name}} is not Ready"
  new_group_delay      = 0
  notify_audit         = false
  notify_no_data       = false
  query                = "avg(last_5m):avg:kubernetes_state.node.status{status:ready} by {kube_node} < 1"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical = "1"
  }
}

resource "datadog_monitor" "k8s_pod_crashlooping" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "{{kube_pod.name}} is in CrashLoopBackOff @slack-ops"
  name                 = "{{kube_pod.name}} is in CrashLoopBackOff"
  new_group_delay      = 0
  notify_audit         = false
  notify_no_data       = false
  query                = "avg(last_5m):avg:kubernetes_state.container.status_report.count.waiting{reason:crashloopbackoff} by {kube_pod} > 0"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical = "0"
  }
}

resource "datadog_monitor" "k8s_pvc_filling" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "PVC {{kube_pvc.name}} is {{value}}% full @slack-ops"
  name                 = "PVC {{kube_pvc.name}} is filling up"
  new_group_delay      = 0
  notify_audit         = false
  notify_no_data       = false
  query                = "avg(last_5m):avg:kubernetes_state.persistentvolumeclaim.status.phase{*} by {kube_pvc} < 1"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical = "1"
  }
}