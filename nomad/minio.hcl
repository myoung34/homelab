job "minio" {
  datacenters = ["dc1"]

  group "minio" {
    # Vault tokens come from OpenBao on this same node. After a reboot the
    # login can fail before OpenBao is up; Nomad then fails the task outright
    # (the restart policy is skipped), so retry on a flat 30s rather than the
    # default exponential backoff that grows to 1h across reboots.
    reschedule {
      delay          = "30s"
      delay_function = "constant"
      unlimited      = true
    }

    network {
      port "api" {
        static = 9000
      }

      port "http" {
        static = 9001
      }
    }

    task "minio" {
      driver = "docker"

      identity {
        name = "vault_default"
        aud  = ["vault.io"]
        file = false
        env  = false
      }

      vault {
        policies = ["minio"]
      }

      env {
        TZ = "America/Chicago"
      }

      template {
        data = <<EOH
MINIO_ROOT_USER="{{with secret "secret/data/minio"}}{{.Data.data.MINIO_ROOT_USER}}{{end}}"
MINIO_ROOT_PASSWORD="{{with secret "secret/data/minio"}}{{.Data.data.MINIO_ROOT_PASSWORD}}{{end}}"
EOH

        destination = "secrets/config.env"
        env         = true
      }

      config {
        image      = "pgsty/silo:RELEASE.2026-12-26T00-00-00Z"
        force_pull = true

        command = "server"

        args = [
          "--address",
          "0.0.0.0:9000",
          "--console-address",
          ":9001",
          "/data"
        ]

        ports = ["api", "http"]

        volumes = [
          "/volume1/minio:/data"
        ]
      }

      resources {
        memory = 1024
      }
    }
  }
}
