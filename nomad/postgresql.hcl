job "postgresql" {
  datacenters = ["dc1"]

  group "postgresql" {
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
      port "postgresql" {
        static = 5432
      }
    }

    task "postgresql" {
      driver = "docker"

      # Explicit workload identity for Vault
      identity {
        name = "vault_default"
        aud  = ["vault.io"]
        file = false
        env  = false
      }

      vault {
        policies = ["nomad-server"]
      }

      template {
        data = <<EOH
POSTGRES_USER="{{with secret "secret/data/postgresql"}}{{.Data.data.admin_user}}{{end}}"
POSTGRES_PASSWORD="{{with secret "secret/data/postgresql"}}{{.Data.data.admin_password}}{{end}}"
EOH

        destination = "secrets/config.env"
        env         = true
      }

      config {
        # Postgres 16 plus pgvector and VectorChord, for immich
        # (k8s/prod/immich). The data dir is PG16: a new major needs a
        # pg_upgrade, not a tag bump (Renovate's v18/v19 bumps were never
        # applied). VectorChord has no PG19 build.
        image      = "ghcr.io/immich-app/postgres:16-vectorchord1.1.1-pgvector0.8.7"
        force_pull = true

        entrypoint = ["docker-entrypoint.sh"]
        args       = ["postgres", "-c", "shared_preload_libraries=vchord.so"]

        ports = ["postgresql"]

        volumes = [
          "/volume1/postgresql/data:/var/lib/postgresql/data"
        ]
      }

      user = "999"

      resources {
        memory = 2048
      }
    }
  }
}
