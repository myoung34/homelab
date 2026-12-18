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
