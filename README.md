# Kong DB-less — strip_path + key-auth + ACL POC (dev/sit env separation)

Proves that Kong can:
1. Route `/dev/v1/service-a` and `/sit/v1/service-a` to separate upstream containers while the **upstream only ever sees `/v1/service-a`** — no env prefix leaks through.
2. Enforce **ACL group membership** so consumers can only reach their permitted environment(s).

## Architecture

```
Client
  │
  ▼
Kong :8000  (DB-less, key-auth + ACL)
  │
  ├── GET /dev/v1/service-a  ──[group: dev]──►  monolith-a-dev :8081
  │                                              sees: /v1/service-a
  ├── GET /sit/v1/service-a  ──[group: sit]──►  monolith-a-sit :8082
  │                                              sees: /v1/service-a
  ├── GET /dev/v1/service-b  ──[group: dev]──►  monolith-b-dev :8083
  │                                              sees: /v1/service-b
  └── GET /sit/v1/service-b  ──[group: sit]──►  monolith-b-sit :8084
                                                 sees: /v1/service-b
```

## Consumers and API keys

| Consumer        | ACL groups    | API key           | /dev/* | /sit/* |
|-----------------|---------------|-------------------|--------|--------|
| consumer-dev    | dev           | dev-api-key-123   | 200    | 403    |
| consumer-sit    | sit           | sit-api-key-123   | 403    | 200    |
| consumer-admin  | dev, sit      | admin-api-key-123 | 200    | 200    |
| *(no key)*      | —             | —                 | 401    | 401    |

Pass the key in the `x-api-key` header:

```bash
curl -H "x-api-key: dev-api-key-123"   http://localhost:8000/dev/v1/service-a  # 200
curl -H "x-api-key: dev-api-key-123"   http://localhost:8000/sit/v1/service-a  # 403
curl -H "x-api-key: admin-api-key-123" http://localhost:8000/sit/v1/service-a  # 200
```

## How ACL enforcement works

Both `key-auth` and `acl` plugins are required — `acl` alone cannot identify the caller:

1. **key-auth** (global) — validates the `x-api-key` header and resolves which consumer is making the request.
2. **acl** (per-route) — checks that the resolved consumer belongs to the route's `allow` group. Returns 403 if the consumer's groups don't match.

In `kong.yml`, each route declares its allowed group inline:

```yaml
routes:
  - name: route-dev-service-a
    paths: [/dev/v1/service-a]
    plugins:
      - name: acl
        config:
          allow: [dev]     # only consumers in the "dev" group may pass
```

Consumers are assigned groups via the `acls` field:

```yaml
consumers:
  - username: consumer-admin
    keyauth_credentials:
      - key: admin-api-key-123
    acls:
      - group: dev   # belongs to both groups
      - group: sit
```

## How strip_path achieves clean upstream paths

In `kong.yml` each service URL already contains the base path:

```yaml
- name: svc-a-dev
  url: http://monolith-a-dev:8081/v1/service-a   # ← base path here
  routes:
    - paths: [/dev/v1/service-a]
      strip_path: true                             # ← strips the whole route prefix
```

Step-by-step for `GET /dev/v1/service-a`:

1. Kong matches route `/dev/v1/service-a`
2. `strip_path: true` removes `/dev/v1/service-a` → remaining: *(empty)*
3. Remaining appended to service URL: `http://monolith-a-dev:8081/v1/service-a`
4. Upstream receives `GET /v1/service-a` ✓

For `GET /dev/v1/service-a/users/42`:

1. Strip `/dev/v1/service-a` → remaining: `/users/42`
2. Upstream receives `GET /v1/service-a/users/42` ✓

## Prerequisites

- Docker + Docker Compose
- `curl` and `python3` (only for the test script)

## Quick start

```bash
# 1. Start all containers
docker compose up -d

# 2. Run the verification tests (waits for Kong automatically)
chmod +x test.sh
./test.sh
```

## Expected output

```
────────────────────────────────────────────────────────────────
Kong DB-less — key-auth + ACL access control matrix
────────────────────────────────────────────────────────────────

consumer-dev (group: dev) — allowed on /dev/*, blocked on /sit/*
  PASS  /dev/v1/service-a                    key=dev-api-key-123      → 200
  PASS  /sit/v1/service-a                    key=dev-api-key-123      → 403
  PASS  /dev/v1/service-b                    key=dev-api-key-123      → 200
  PASS  /sit/v1/service-b                    key=dev-api-key-123      → 403

consumer-sit (group: sit) — allowed on /sit/*, blocked on /dev/*
  PASS  /dev/v1/service-a                    key=sit-api-key-123      → 403
  PASS  /sit/v1/service-a                    key=sit-api-key-123      → 200
  ...

consumer-admin (groups: dev + sit) — allowed everywhere
  PASS  /dev/v1/service-a                    key=admin-api-key-123    → 200
  PASS  /sit/v1/service-a                    key=admin-api-key-123    → 200
  ...

no key — all routes return 401
  PASS  /dev/v1/service-a                    key=<no key>             → 401
  ...

────────────────────────────────────────────────────────────────
SUMMARY
────────────────────────────────────────────────────────────────

  Token                   /dev/*          /sit/*
  ──────────────────────  ──────────────  ──────────────
  dev-api-key-123         200 (allow)     403 (deny)
  sit-api-key-123         403 (deny)      200 (allow)
  admin-api-key-123       200 (allow)     200 (allow)
  <no key>                401 (unauth)    401 (unauth)

  All 16 tests passed.
```

## Hot-reload config (no restart needed)

```bash
# Edit kong.yml then push it live:
curl -X POST http://localhost:8001/config -F config=@kong.yml
```

## Checking upstream logs directly

```bash
# See exactly what path each container received from Kong
docker compose logs monolith-a-dev
docker compose logs monolith-a-sit
docker compose logs monolith-b-dev
docker compose logs monolith-b-sit
```

## Cleanup

```bash
docker compose down
```

## Files

| File | Purpose |
|---|---|
| `docker-compose.yml` | Kong + 4 mock upstream containers |
| `kong.yml` | Declarative Kong config — routes, strip_path, key-auth, ACL, consumers |
| `mock_server.py` | Tiny Python HTTP server shared by all 4 upstreams |
| `test.sh` | Tests all 16 combinations of (key × route) and asserts correct HTTP status |
