resource "datadog_monitor" "all_nomad_jobs_have_died" {
  draft_status         = "published"
  evaluation_delay     = 0
  include_tags         = true
  message              = "All nomad jobs have died\n@slack-ops"
  name                 = "All nomad jobs have died"
  new_group_delay      = 0
  notify_audit         = false
  notify_no_data       = false
  query                = "sum(last_5m):sum:nomad.job.running{!job:!consul} < 1"
  renotify_interval    = 0
  renotify_occurrences = 0
  require_full_window  = false
  tags                 = ["component:nomad", "team:homelab"]
  timeout_h            = 0
  type                 = "query alert"
  monitor_thresholds {
    critical = "1"
  }
}
