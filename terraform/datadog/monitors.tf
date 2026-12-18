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

# Bearer token for the webhook below. The resource schema marks `value`
# Sensitive (fwprovider/resource_datadog_webhook_custom_variable.go), so the
# token stays out of plan output. The same token must exist at Vault kv
# secret/kagent/cpu-saturation-receiver (key: token) - that is what
# k8s/prod/descheduler/cpu-saturation-receiver.yaml serves to the receiver.
resource "datadog_webhook_custom_variable" "cpu_saturation_token" {
  name      = "cpu_saturation_token"
  value     = var.cpu_saturation_token
  is_secret = true
}

# Fires on every cpu_saturated alert transition. @webhook-cpu-saturation-tainter
# in the monitor message below is what triggers it; the receiver parses the
# body, adds/removes the homelab/cpu-saturated=true:NoSchedule taint on the
# node, and the descheduler's includedTaints (cpu-saturated) evicts from it.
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

resource "datadog_monitor" "cpu_saturated" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "{{host.name}} 5-min load per core averaged {{value}} over 30m.\nOn the 4-core Pis this means runnable tasks are queuing: exec probes (4s timeouts) start failing and pods crash-loop. Check `talosctl -n <node> read /proc/pressure/cpu` and `kubectl top pods -A --sort-by=cpu` for the node.\n@slack-ops @webhook-cpu-saturation-tainter"
  name                 = "CPU saturated on {{host.name}}"
  new_group_delay      = 0
  notify_audit         = false
  notify_no_data       = false
  query                = "avg(last_30m):avg:system.load.norm.5{*} by {host} > 4"
  renotify_interval    = 720
  renotify_occurrences = 0
  require_full_window  = false
  tags                 = ["component:node", "team:homelab"]
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical          = "4"
    critical_recovery = "3"
  }
}

resource "datadog_monitor" "nas_space_low" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "Disk {{host.name}} usage at {{value}}%. Threshold: {{threshold}}.\\n@slack-ops"
  name                 = "Disk space low on {{host.name}}"
  new_group_delay      = 0
  notify_audit         = false
  notify_no_data       = false
  query                = "avg(last_1h):avg:system.disk.in_use{device:host_filesystem} by {host} > 0.8"
  renotify_interval    = 720
  renotify_occurrences = 0
  require_full_window  = false
  tags                 = ["component:nas", "team:homelab"]
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical = "0.8"
  }
}