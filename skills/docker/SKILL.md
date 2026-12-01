---
name: docker
description: Run the app, its database and every test tier in Docker Compose, so any agent on any machine can start the project with one command. Use when setting up a project, adding a dependency service, or running checks.
---

# Docker

Nothing needs to be installed on the host except Docker. The SDK, the database and the tools run in containers.

## Files

```
Dockerfile          # multi-stage: sdk (build + test) -> AOT publish -> runtime-deps
.dockerignore       # bin/, obj/, .git/, TestResults/, StrykerOutput/
compose.yaml        # db, api, and one service per check
db/migrate.sh       # applies new migrations, in order, once each
db/migrations/      # 0001_create_stock.sql, 0002_add_reserved.sql, ...
```

## Dockerfile

- Build stage: `mcr.microsoft.com/dotnet/sdk:<version>-noble-aot` (has clang and the native toolchain for Native AOT).
- Copy project files first and `dotnet restore`, then copy the rest (layer caching).
- Publish with `-r linux-x64` and `PublishAot=true`.
- Final stage: `mcr.microsoft.com/dotnet/runtime-deps:<version>-noble-chiseled`. Run as non-root. No SDK and no shell in the final image.

## compose.yaml

- `db`: PostgreSQL with a healthcheck (`pg_isready`). No init scripts.
- `migrate`: the same `postgres` image, runs `db/migrate.sh` against `db` and exits. `depends_on: db: condition: service_healthy`.
- `api`: built from the Dockerfile, `depends_on: migrate: condition: service_completed_successfully`, connection string from an environment variable.
- Check services share one SDK image and mount the source, behind `profiles` so `docker compose up` starts only the app:
  - `test`: `dotnet test` for all test projects (depends on `migrate`, like `api`).
  - `mutation`: `dotnet tool restore && dotnet stryker`.
- Keep a NuGet cache volume so repeated runs are fast.

## Schema changes (migrations)

PostgreSQL runs `/docker-entrypoint-initdb.d` scripts only on an empty volume, so an `init.sql` that changes never reaches an existing database (inventory run 2 had to tell people to run `docker compose down -v`). Use forward-only SQL migrations instead:

- One file per change: `db/migrations/<NNNN>_<what>.sql`, numbered with four digits. Plain SQL, no migration framework (nothing to break Native AOT, nothing in the app).
- **Never edit a migration that is on `main`.** Change the schema with a new file.
- A migration that adds a `NOT NULL` column gives it a `DEFAULT` or fills it in the same file, so existing rows stay valid.
- Constraints that repeat domain rules are added in migrations too (`ALTER TABLE ... ADD CONSTRAINT ... CHECK (...)`).
- Moving an existing project from `init.sql`: the old file becomes `0001_<what>.sql` unchanged, with `CREATE ... IF NOT EXISTS`, so it is safe on databases the old `init.sql` already created (inventory run 3).

`db/migrate.sh` records what ran in `schema_migrations` and runs each new file in its own transaction:

```sh
#!/bin/sh
# Applies db/migrations/*.sql in order, each once. Connection from PGHOST, PGUSER, PGPASSWORD, PGDATABASE.
set -eu
psql -v ON_ERROR_STOP=1 -q -c "CREATE TABLE IF NOT EXISTS schema_migrations (version text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now())"
for file in /migrations/*.sql; do
  version=$(basename "$file" .sql)
  if [ -z "$(psql -tAc "SELECT 1 FROM schema_migrations WHERE version = '$version'")" ]; then
    echo "Applying $version"
    { cat "$file"; echo; echo "INSERT INTO schema_migrations (version) VALUES ('$version');"; } \
      | psql -v ON_ERROR_STOP=1 -q --single-transaction
  fi
done
```

```yaml
  migrate:
    image: postgres:17
    environment: { PGHOST: db, PGUSER: app, PGPASSWORD: app, PGDATABASE: app }
    volumes:
      - ./db/migrations:/migrations:ro
      - ./db/migrate.sh:/migrate.sh:ro
    entrypoint: ["sh", "/migrate.sh"]
    depends_on:
      db: { condition: service_healthy }
```

Check: running `docker compose run --rm migrate` twice in a row applies nothing the second time, and the tests pass against a database that was migrated step by step, not only against a fresh one.

## Commands (put them in the project README)

| Goal | Command |
| --- | --- |
| Run the app | `docker compose up --build api` |
| Apply new migrations | `docker compose run --rm migrate` |
| Agent loop / PR tests | `docker compose run --rm test` |
| Mutation testing | `docker compose run --rm mutation` |
| Clean up | `docker compose down -v` |

## Rules

- A check that does not run in Compose does not exist. Add a service for it.
- Connection strings and secrets come from environment variables, never from committed files. Local development defaults may live in `compose.yaml`.
- Pin image tags to a major version (`postgres:17`, `sdk:10.0-noble-aot`).

## When Docker itself needs help

Some agent sandboxes have Docker installed but not running, or send all traffic through a TLS-inspecting proxy (inventory runs 1 and 2). These are fixes for the machine, not for the project: never commit them.

- No daemon: start it (`dockerd > /tmp/dockerd.log 2>&1 &`) and wait for `docker info`.
- Containers cannot reach the network: run them with `--network host` and pass `HTTPS_PROXY`.
- Docker Hub answers 429 (rate limit): pull the same image from `mirror.gcr.io/library/<image>:<tag>` and re-tag it locally (`docker tag mirror.gcr.io/library/postgres:17 postgres:17`).
- `dotnet restore` in a container fails TLS: build a local image `FROM` the SDK image that copies the proxy CA into `/usr/local/share/ca-certificates/` and runs `update-ca-certificates`, and tag it with the SDK image's name, so the committed `compose.yaml` and `Dockerfile` stay unchanged.

Record in the experiment log which of these the run needed.
