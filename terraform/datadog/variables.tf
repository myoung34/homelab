variable "cpu_saturation_token" {
  description = "Bearer token the cpu-saturation-tainter webhook sends; must match Vault kv secret/kagent/cpu-saturation-receiver (key: token). Set via TF_VAR_cpu_saturation_token."
  type        = string
  sensitive   = true
}

variable "cpu_saturation_receiver_url" {
  description = "Tailscale funnel URL of k8s/prod/descheduler/cpu-saturation-receiver.yaml."
  type        = string
}
