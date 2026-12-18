# CPU saturation saturation loop: the monitor above fires @webhook-cpu-saturation-tainter,
# which POSTs here with a bearer token held in Vault kv secret/kagent/cpu-saturation-receiver.
# The receiver (k8s/prod/descheduler/cpu-saturation-receiver.yaml) toggles the
# homelab/cpu-saturated taint; descheduler evicts off tainted nodes. See that file.
resource "datadog_webhook_custom_variable" "cpu_saturation_token" {
  name      = "cpu-saturation-token"
  value     = var.cpu_saturation_token
  is_secret = true
  payload_options {
    custom_header_value = true
  }
}

resource "datadog_webhook" "cpu_saturation_tainter" {
  name           = "cpu-saturation-tainter"
  url            = var.cpu_saturation_receiver_url
  encode_as      = "json"
  custom_headers = ["Authorization: Bearer ${datadog_webhook_custom_variable.cpu_saturation_token.value}"]
  payload        = <<~JSON
    {
      "title": "%%monitor_name%%",
      "alert_id": %%monitor_id%%,
      "alert_transition": "%%alert_transition%%",
      "group_values": %%json(group_values)%%,
      "alert_transitions": %%json(alert_transitions)%%
    }
  JSON
}