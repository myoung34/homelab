job "fluent-bit" {
  datacenters = ["dc1"]
  type        = "service"

  group "fluent-bit" {
    # Vault tokens come from OpenBao on this same node. After a reboot the
    # login can fail before OpenBao is up; Nomad then fails the task outright
    # (the restart policy is skipped), so retry on a flat 30s rather than the
    # default exponential backoff that grows to 1h across reboots.
    reschedule {
      delay          = "30s"
      delay_function = "constant"
      unlimited      = true
    }

    constraint {
      attribute = "${node.unique.name}"
      value     = "bigNASty"
    }

    # Host networking so in_tcp sees each Talos node's real address. Bridged,
    # every connection arrived from Docker's proxy (172.17.0.1). Same as
    # netbootxyz. The static ports below still reserve 5044-5046.
    network {
      mode = "host"

      port "syslog" {
        static = 5044
      }

      port "syslog2" {
        static = 5045
      }

      port "syslog3" {
        static = 5046
      }
    }

    task "fluent-bit" {
      driver = "docker"

      identity {
        name = "vault_default"
        aud  = ["vault.io"]
        file = false
        env  = false
      }

      vault {
        disable_file = true
        policies     = ["datadog"]
      }

      template {
        data = <<EOH
DD_API_KEY="{{with secret "secret/data/datadog"}}{{.Data.data.DD_API_KEY}}{{end}}"
EOH

        destination = "secrets/config.env"
        env         = true
      }

      template {
        data = <<EOH
# Every part optional so nothing fails to parse (failures are dropped).
# Shapes seen:
#   <30>Nov 30 09:47:33 hallwayap 7845584d5a38,U6-Lite-6.7.57+15670: kernel: ...
#   <30>Nov 30 09:46:43 DreamMachinePro DreamMachinePro earlyoom[1892]: ...
#   <30>officeuswlite 68d79a4f136b,USW_FLEX_MINI-2.1.6.762: INF-DB: ...
#   <14>Nov 30 09:40:19 bigNASty Connection: User [x] from [ip] signed in ...
# The UDM repeats its hostname. Timestamps stay as received: UniFi and DSM
# send local time without a zone.
[PARSER]
    Name        rfc3164
    Format      regex
    Regex       ^(?:<(?<pri>[0-9]{1,3})>)?(?:(?<syslog_time>[A-Z][a-z]{2} [ 0-9][0-9] [0-9]{2}:[0-9]{2}:[0-9]{2}) )?(?:(?<hostname>[^ :\[]+) )?(?:\k<hostname> )?(?:(?<device_mac>[0-9a-f]{12}),(?<device_model>[^: ]+): )?(?:(?<appname>[^ :\[]+)(?:\[(?<pid>[0-9]+)\])?: )?(?<message>.*)$
EOH

        destination = "local/parsers.conf"
      }

      template {
        data = <<EOH
[SERVICE]
    Flush        1
    Parsers_File /opt/parsers.conf

[INPUT]
    Name                syslog
    Mode                udp
    Port                5044
    Parser              rfc3164
    Tag                 unifi
    Buffer_Chunk_Size   32000
    Buffer_Max_Size     64000
    Receive_Buffer_Size 512000

[INPUT]
    Name                syslog
    Mode                udp
    Port                5045
    Parser              rfc3164
    Tag                 nas
    Buffer_Chunk_Size   32000
    Buffer_Max_Size     64000
    Receive_Buffer_Size 512000

[INPUT]
    Name                tcp
    Port                5046
    Format              json
    Tag                 talos
    # Talos' kernel/service log lines carry no hostname; record the sender
    # so Datadog monitors can name the node (e.g. Pi 5 macb TX stalls).
    Source_Address_Key  talos_node

# Drop noise before it's shipped. Two UniFi patterns were 4.98M of
# 5.03M lines/day: the U7-Lite's APUpdateBeaconFrame kernel spam and
# wevent restart chatter. Talos auditd (BPF load/unload, syscalls) was
# 718k of 1.17M talos lines/day. The UniFi update monitors match
# fw-download / ubnt-dpi-util lines, which still pass.
# Exclude rules OR together. wevent is checked as the parsed program
# name too, since the parser moves "/sbin/wevent[123]:" out of message.
[FILTER]
    Name    grep
    Match   unifi
    Exclude message (APUpdateBeaconFrame|wevent)
    Exclude appname wevent

[FILTER]
    Name    grep
    Match   talos
    Exclude talos-service ^auditd$

# Of the ~666k talos lines/day left after auditd: ~156k were machined
# logging every poll from the console dashboard ("unary Success
# {authorized based on PID ... service \"dashboard\""), ~74k were
# controller-runtime DEBUG lines, ~56k were etcd's info-level "trace"
# dumps. etcd's warn lines ("apply request took too long") still pass.
[FILTER]
    Name       grep
    Match      talos
    Logical_Op and
    Exclude    talos-service ^machined$
    Exclude    msg unary Success \{authorized based on PID

[FILTER]
    Name       grep
    Match      talos
    Logical_Op and
    Exclude    talos-service ^controller-runtime$
    Exclude    msg ^\S+ DEBUG\s

[FILTER]
    Name       grep
    Match      talos
    Logical_Op and
    Exclude    talos-service ^etcd$
    Exclude    msg ^trace$

# Datadog reads message, status and hostname by those names. Talos sends msg
# and talos-level, so its lines showed blank with status always info (65k
# warn + 1k error lines/day hidden). Runs after the grep filters above,
# which match on msg.
[FILTER]
    Name   modify
    Match  talos
    Rename msg message
    Copy   talos-level status
    Add    service talos

# talos_node: "tcp://192.168.1.69:43122" -> "192.168.1.69", plus hostname
# set to the node's Datadog host (cluster11-prod) so Talos and container
# logs line up. Syslog: status from the PRI severity.
[FILTER]
    Name   lua
    Match  talos
    script /opt/filters.lua
    call   talos_node

[FILTER]
    Name   lua
    Match_Regex ^(unifi|nas)$
    script /opt/filters.lua
    call   syslog_status

# Only where nothing above set it.
[FILTER]
    Name  modify
    Match *
    Add   hostname bigNASty

[FILTER]
    Name  modify
    Match unifi
    Add service unifi

[FILTER]
    Name  modify
    Match nas
    Add service synology

[OUTPUT]
    Name           datadog
    Match          *
    Host           http-intake.logs.datadoghq.com
    TLS            on
    apikey         ${DD_API_KEY}
    dd_source      bigNASty
    dd_tags        env:home
EOH

        destination = "local/fluent-bit.conf"
      }

      template {
        data = <<EOH
-- Talos node IP -> Datadog host. Same nodes as terraform/talos; a node
-- missing here falls back to its IP.
local nodes = {
  ["192.168.1.19"] = "cluster11",
  ["192.168.1.21"] = "cluster12",
  ["192.168.1.22"] = "cluster13",
  ["192.168.1.23"] = "cluster14",
  ["192.168.1.24"] = "cluster21",
  ["192.168.1.25"] = "cluster22",
  ["192.168.1.26"] = "cluster23",
  ["192.168.1.27"] = "cluster24",
  ["192.168.1.32"] = "cluster41",
  ["192.168.1.69"] = "klipper",
}

function talos_node(tag, ts, r)
  local a = r["talos_node"]
  if not a then return 0, ts, r end
  local ip = string.match(a, "^%a+://%[?([^%]]-)%]?:%d+$") or a
  r["talos_node"] = ip
  r["hostname"] = nodes[ip] and (nodes[ip] .. "-prod") or ip
  return 1, ts, r
end

-- PRI = facility * 8 + severity (RFC 3164).
local severity = { [0] = "emergency", "alert", "critical", "error", "warn", "notice", "info", "debug" }

function syslog_status(tag, ts, r)
  local p = tonumber(r["pri"])
  if not p then return 0, ts, r end
  r["status"] = severity[p % 8]
  return 1, ts, r
end
EOH

        destination = "local/filters.lua"
      }

      config {
        image        = "fluent/fluent-bit:latest"
        force_pull   = true
        network_mode = "host"

        args = [
          "-c",
          "/opt/fluent-bit.conf"
        ]

        volumes = [
          "local/parsers.conf:/opt/parsers.conf",
          "local/fluent-bit.conf:/opt/fluent-bit.conf",
          "local/filters.lua:/opt/filters.lua"
        ]
      }

      resources {
        cpu    = 300
        memory = 256
      }
    }
  }
}
