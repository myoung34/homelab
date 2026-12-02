Datadog
=====

Monitors and log pipelines. Synthetics tests (and the monitors they own)
aren't managed here.

State lives in the shared `terraform` bucket on Fastly object storage, same as
the other stacks. The provider reads `DD_API_KEY` / `DD_APP_KEY`; the cluster's
`datadog` secret holds both. Run it under the repo's `.envrc` (direnv): it
sets the `AWS_*_CHECKSUM_*` vars Fastly needs, and without them the plan
works but the apply fails to save state (`PutObject` 400 `InvalidRequest`).

```sh
cd terraform/datadog
export AWS_REQUEST_CHECKSUM_CALCULATION=when_required  # already set by .envrc
export AWS_RESPONSE_CHECKSUM_VALIDATION=when_required
S=$(kubectl -n datadog get secret datadog -o json)
export DD_API_KEY=$(echo "$S" | jq -r '.data["api-key"]' | base64 -d)
export DD_APP_KEY=$(echo "$S" | jq -r '.data["app-key-secret"]' | base64 -d)
aws-vault exec -n fastly -- terraform plan
```

`datadog_monitor.agent_not_reporting` always shows `+ new_host_delay = 300`:
the field is deprecated and the API no longer returns it. Harmless.

Change monitors here, not in the Datadog UI; UI edits show up as drift on the
next plan.
