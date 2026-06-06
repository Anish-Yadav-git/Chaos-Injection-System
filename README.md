# Chaos Engineering Lite — Event-Driven Microservices Platform

An event-driven chaos engineering sandbox built with Spring Boot 3, Spring Cloud 2023,
Kafka (KRaft), Redis, Debezium CDC, and React. All inter-service coordination is asynchronous;
synchronous calls are limited to validation paths protected by Resilience4j.

## Architecture

```
                              ┌─────────────────────────────┐
                              │    React Dashboard :3000    │
                              │  Dashboard | Users | Orders │
                              │  Chaos Lab | Event Stream   │
                              └──────────────┬──────────────┘
                                             │ (JWT)
                              ┌──────────────▼──────────────┐
                              │   API Gateway :8080         │
                              │   Spring Cloud Gateway +    │
                              │   LoadBalancer (lb://...)   │
                              └──┬────────┬────────┬────────┘
                                 │        │        │
                  ┌──────────────▼──┐ ┌───▼────┐ ┌─▼────────────┐
                  │  user-service   │ │ order  │ │ chaos-service │
                  │    :8081        │◄┤:8082   │ │    :8083      │
                  │  (Postgres      │ │(Feign  │ │  control plane│
                  │   userdb)       │ │ lb://) │ │               │
                  └────┬──────┬─────┘ └─┬──┬───┘ └──┬──────┬─────┘
                       │      │         │  │        │      │
                  ┌────▼──┐ ┌─▼─────────▼──▼──┐ ┌───▼─┐ ┌──▼────┐
                  │ WAL   │ │   Apache Kafka  │ │Redis│ │Eureka │
                  │(logic)│ │     (KRaft)     │ │cache│ │:8761  │
                  └──┬────┘ │  orders.events  │ │rules│ └───────┘
                     │      │  chaos.events   │ │audit│
                ┌────▼────┐ │  cdc.public.*   │ └─────┘
                │Debezium │ │  system.metrics │
                │ :8084   ├─┤                 │
                └─────────┘ └──────┬──────────┘
                                   │
                 ┌─────────────────┼─────────────────┐
            ┌────▼────┐  ┌─────────▼──────┐   ┌──────▼──────┐
            │Prometheus│  │  Grafana :3001 │   │ Zipkin :9411│
            │  :9090   │  │ event-driven + │   │  tracing    │
            └──────────┘  │ chaos dashboards│   └─────────────┘
                          └────────────────┘
```

### Event topology

| Topic              | Producer            | Consumers                       | Purpose                                    |
|--------------------|---------------------|---------------------------------|--------------------------------------------|
| `orders.events`    | order-service, chaos-service (backlog) | (any)       | Domain events: `OrderCreatedEvent`, `OrderFailedEvent` |
| `chaos.events`     | chaos-service       | user-service, order-service     | `FailureInjectedEvent` control plane        |
| `cdc.public.users` | Debezium            | chaos-service                   | Row-level CDC of `userdb.public.users`      |
| `cdc.public.orders`| Debezium            | chaos-service                   | Row-level CDC of `orderdb.public.orders`    |
| `system.metrics`   | chaos-service       | (Kafka UI / inspection)         | Aggregated CDC counters                     |
| `*.DLT`            | Spring Kafka error  | operators                       | Dead-letter topics for poison messages       |

---

## Prerequisites (macOS)

### Required software

| Tool | Minimum Version | Install via Homebrew |
|---|---|---|
| **Java (JDK)** | 17+ | `brew install openjdk@17` |
| **Maven** | 3.9+ | `brew install maven` |
| **Node.js** | 18+ | `brew install node` |
| **Docker** | 24+ | Install [Docker Desktop for Mac](https://www.docker.com/products/docker-desktop/) |
| **Git** | any | `brew install git` (usually pre-installed on macOS) |

> **Note for Apple Silicon (M1/M2/M3)**: Docker Desktop for Mac supports ARM64 natively.
> All Docker images used in this project have multi-arch support. No extra config needed.

### Install Homebrew (if you don't have it)

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
```

### Install all prerequisites at once

```bash
brew install openjdk@17 maven node git

# Add Java to PATH (if not auto-linked)
echo 'export PATH="/opt/homebrew/opt/openjdk@17/bin:$PATH"' >> ~/.zshrc
source ~/.zshrc

# Verify
java -version    # should show 17.x
mvn --version    # should show 3.9+
node --version   # should show 18+
docker --version # should show 24+
```

### Docker Desktop settings (recommended)

Open Docker Desktop → Settings → Resources:
- **CPUs**: At least 4
- **Memory**: At least 6 GB (8 GB recommended — this runs 16 containers)
- **Disk**: At least 20 GB

---

## Quick Start — Full Stack (Docker)

This builds all Java services and starts the entire 16-container stack.

```bash
# 1. Clone and enter the project
cd ~/Desktop/"Chao Injection System"/Chaos-Injection-System

# 2. Build all Java modules (skip tests for speed)
./mvnw package -DskipTests

# 3. Start everything
docker compose up -d --build

# 4. Wait ~90s for services to converge (Eureka → Kafka → services → Debezium)
echo "Waiting 90s for services to start..."
sleep 90

# 5. Run the smoke test
bash scripts/smoke-test.sh
```

### Check that everything is running

```bash
docker compose ps
```

You should see all containers in a `running` or `healthy` state.

### View logs (if something isn't starting)

```bash
# All logs
docker compose logs -f

# Specific service
docker compose logs -f user-service
docker compose logs -f kafka
```

### Stop everything

```bash
docker compose down

# To also remove data volumes (full reset)
docker compose down -v
```

---

## Quick Start — Local Dev (no Docker for Java services)

Run infrastructure in Docker, but Spring Boot services natively on your Mac for faster
development cycles and hot-reload.

### Step 1: Start infrastructure only

```bash
docker compose up -d postgres kafka redis debezium zipkin prometheus grafana discovery-server
```

### Step 2: Wait for infra to be healthy (~30s)

```bash
# Check health
docker compose ps
```

### Step 3: Start Spring Boot services (each in a separate terminal tab)

```bash
# Terminal 1 — API Gateway
./mvnw -pl api-gateway spring-boot:run

# Terminal 2 — User Service
./mvnw -pl user-service spring-boot:run

# Terminal 3 — Order Service
./mvnw -pl order-service spring-boot:run

# Terminal 4 — Chaos Service
./mvnw -pl chaos-service spring-boot:run
```

> **Tip**: On macOS, use iTerm2 or Terminal.app's tabs (`⌘T`) to run each service
> in a separate tab. Press `Ctrl+C` to stop any service.

### Step 4: Start the frontend

```bash
# Terminal 5
cd frontend
npm install
npm run dev
```

The frontend dev server starts at http://localhost:3000 with hot-reload.

---

## Service URLs

| Service             | URL                                   |
|---------------------|---------------------------------------|
| React Dashboard     | http://localhost:3000                 |
| API Gateway         | http://localhost:8080                 |
| Eureka Dashboard    | http://localhost:8761                 |
| User Service        | http://localhost:8081                 |
| Order Service       | http://localhost:8082                 |
| Chaos Service       | http://localhost:8083                 |
| Debezium Connect    | http://localhost:8084                 |
| Kafka UI            | http://localhost:8090                 |
| Kafka (external)    | localhost:9094                        |
| Postgres            | localhost:5432 (chaos/chaos123)       |
| Redis               | localhost:6379                        |
| Swagger UI          | http://localhost:8080/swagger-ui.html |
| Prometheus          | http://localhost:9090                 |
| Grafana             | http://localhost:3001 (admin/admin)   |
| Zipkin              | http://localhost:9411                 |
| Kafka exporter      | http://localhost:9308/metrics         |
| Redis exporter      | http://localhost:9121/metrics         |

---

## API Reference

### Auth (via Gateway)

```bash
# Login (returns JWT token)
curl -s -X POST http://localhost:8080/api/auth/login \
  -H "Content-Type: application/json" \
  -d '{"username":"admin","password":"admin"}' | python3 -m json.tool

# Save token for subsequent requests
TOKEN=$(curl -s -X POST http://localhost:8080/api/auth/login \
  -H "Content-Type: application/json" \
  -d '{"username":"admin","password":"admin"}' | python3 -c "import sys,json; print(json.load(sys.stdin)['token'])")
echo $TOKEN
```

### Users

```bash
# List all users
curl -s http://localhost:8081/api/users | python3 -m json.tool

# Create a user
curl -s -X POST http://localhost:8081/api/users \
  -H "Content-Type: application/json" \
  -d '{"name":"Alice","email":"alice@example.com"}' | python3 -m json.tool

# Get user by ID
curl -s http://localhost:8081/api/users/1 | python3 -m json.tool

# Update user
curl -s -X PUT http://localhost:8081/api/users/1 \
  -H "Content-Type: application/json" \
  -d '{"name":"Alice Updated","email":"alice@example.com"}' | python3 -m json.tool

# Delete user
curl -s -X DELETE http://localhost:8081/api/users/1
```

### Orders (calls user-service via Feign)

```bash
# List all orders
curl -s http://localhost:8082/api/orders | python3 -m json.tool

# Create an order (triggers Feign call to validate user)
curl -s -X POST http://localhost:8082/api/orders \
  -H "Content-Type: application/json" \
  -d '{"userId":1,"product":"Laptop","quantity":1,"price":999.99}' | python3 -m json.tool

# Get order by ID
curl -s http://localhost:8082/api/orders/1 | python3 -m json.tool

# Get orders by user
curl -s http://localhost:8082/api/orders/user/1 | python3 -m json.tool

# Update order status
curl -s -X PATCH "http://localhost:8082/api/orders/1/status?status=CONFIRMED" | python3 -m json.tool
```

### Chaos Control (via chaos-service :8083)

```bash
# Get chaos status of all services
curl -s http://localhost:8083/chaos/status | python3 -m json.tool

# Inject a chaos rule
curl -s -X POST http://localhost:8083/chaos/inject \
  -H "Content-Type: application/json" \
  -d '{"service":"user-service","type":"latency","enabled":true,"latencyMs":300,"failureRate":0,"ttlSeconds":60}' \
  | python3 -m json.tool

# Reset all chaos
curl -s -X POST http://localhost:8083/chaos/reset-all | python3 -m json.tool

# View audit log
curl -s http://localhost:8083/chaos/audit | python3 -m json.tool

# List active rules
curl -s http://localhost:8083/chaos/rules | python3 -m json.tool

# CDC stats
curl -s http://localhost:8083/chaos/cdc/stats | python3 -m json.tool

# Start backlog simulator
curl -s -X POST "http://localhost:8083/chaos/backlog/start?total=1000&ratePerSecond=100" | python3 -m json.tool

# Check backlog status
curl -s http://localhost:8083/chaos/backlog/status | python3 -m json.tool

# Stop backlog
curl -s -X POST http://localhost:8083/chaos/backlog/stop | python3 -m json.tool
```

---

## Chaos Scenarios

### Trip the Circuit Breaker

```bash
# 1. Set user-service to fail 80% of requests
curl -s -X POST http://localhost:8083/chaos/inject \
  -H "Content-Type: application/json" \
  -d '{"service":"user-service","type":"failure","enabled":true,"latencyMs":0,"failureRate":80}' \
  | python3 -m json.tool

# 2. Create 15 orders (each calls user-service via Feign)
TOKEN=$(curl -s -X POST http://localhost:8080/api/auth/login \
  -H "Content-Type: application/json" \
  -d '{"username":"admin","password":"admin"}' | python3 -c "import sys,json; print(json.load(sys.stdin)['token'])")

for i in $(seq 1 15); do
  echo "Order $i:"
  curl -s -X POST http://localhost:8080/api/orders \
    -H "Authorization: Bearer $TOKEN" \
    -H "Content-Type: application/json" \
    -d "{\"userId\":1,\"product\":\"Item-$i\",\"quantity\":1,\"price\":9.99}" \
    | python3 -m json.tool
done

# 3. Watch circuit breaker open — orders return fallback
curl -s http://localhost:8082/actuator/health | python3 -m json.tool
```

### Latency Spike

```bash
curl -s -X POST http://localhost:8083/chaos/inject \
  -H "Content-Type: application/json" \
  -d '{"service":"all","type":"latency","enabled":true,"latencyMs":5000,"failureRate":0}' \
  | python3 -m json.tool
```

### Full Service Outage

```bash
curl -s -X POST http://localhost:8083/chaos/inject \
  -H "Content-Type: application/json" \
  -d '{"service":"user-service","type":"service-down","enabled":true,"latencyMs":0,"failureRate":0}' \
  | python3 -m json.tool
```

### Reset Everything

```bash
curl -s -X POST http://localhost:8083/chaos/reset-all | python3 -m json.tool
```

---

## Resilience Patterns Demonstrated

| Pattern          | Where                            | Behavior                                    |
|------------------|----------------------------------|---------------------------------------------|
| Circuit Breaker  | order-service → user-service     | Opens after 50% failure rate, fallback fires |
| Retry            | order-service → user-service     | 3 attempts with 500ms backoff               |
| Time Limiter     | Feign + Resilience4j             | 10s envelope on the user validation call     |
| Bulkhead         | order-service → user-service     | Max 10 concurrent calls                     |
| Rate Limiter     | order-service → user-service     | 20 req/s limit                              |
| Fallback         | Feign fallbackFactory            | Returns cached/default user on failure       |
| Discovery-routed | api-gateway (`lb://`)            | Load-balanced via Eureka, no hard-coded hosts |
| Idempotent consume| Redis-tracked eventId (per svc) | Events replayed without duplicate side effects|
| DLT               | `*.events.DLT`                  | Poison messages quarantined after retries     |
| Cache-aside       | user-service (Redis)             | TTL 120s; invalidated on update/delete       |
| CDC               | Debezium → `cdc.public.*`        | Row-level change events, no dual-writes      |

---

## Event Stream Dashboard

The React app's **Event Stream** tab polls `chaos-service` and renders:

- Per-table CDC counters (`c/u/d/r`) for `users` and `orders`
- Cumulative throughput chart for CDC and synthetic backlog
- Kafka backlog simulator controls (start / stop / progress bar)

---

## Operational Runbook

### Smoke test

```bash
bash scripts/smoke-test.sh
```

### Inspect Kafka from inside the cluster

```bash
docker exec chaos-kafka /usr/bin/kafka-topics --bootstrap-server kafka:9092 --list

docker exec chaos-kafka /usr/bin/kafka-console-consumer \
  --bootstrap-server kafka:9092 \
  --topic orders.events --from-beginning --timeout-ms 5000
```

### Debezium connector status

```bash
curl -s http://localhost:8084/connectors/users-connector/status | python3 -m json.tool
curl -s http://localhost:8084/connectors/orders-connector/status | python3 -m json.tool
```

### Redis introspection

```bash
docker exec chaos-redis redis-cli KEYS '*'
docker exec chaos-redis redis-cli LRANGE chaos:audit 0 10
```

### Re-register Debezium connectors (if CDC topics don't appear)

```bash
docker compose run --rm debezium-init
```

### Grafana

- Default dashboards are provisioned under `monitoring/grafana/provisioning`.
- Login: `admin / admin`.
- Includes `chaos-dashboard` and `event-driven-dashboard` (Kafka lag, Redis ops, CDC rate).

---

## Troubleshooting (macOS-specific)

### Port conflicts

If a port is already in use:

```bash
# Find what's using a port (e.g. 8080)
lsof -i :8080

# Kill it
kill -9 <PID>
```

### Docker Desktop not starting

```bash
# Restart Docker Desktop from the menu bar icon, or:
killall Docker && open -a Docker
```

### Maven wrapper permissions

If `./mvnw` gives a "Permission denied" error:

```bash
chmod +x mvnw
```

### Java version mismatch

```bash
# Check current Java version
java -version

# If wrong version, switch with Homebrew:
brew install openjdk@17
export JAVA_HOME=$(/usr/libexec/java_home -v 17)
```

### Kafka won't start (volume issue after config change)

```bash
# Clear the Kafka data volume
docker compose down -v
docker compose up -d
```

### Frontend npm install fails

```bash
# Clear npm cache and node_modules
cd frontend
rm -rf node_modules package-lock.json
npm install
```

### Apple Silicon (ARM64) image pull issues

All images used support `linux/arm64`. If you see `platform mismatch` warnings:

```bash
# Pull with explicit platform
docker compose pull --ignore-pull-failures
```

---

## Known Behaviors & Gotchas

- **First Feign call cold-start** — the first `order → user` call after a full restart may take
  several seconds while Eureka/LoadBalancer warm up. Feign `connectTimeout=3s` / `readTimeout=8s`
  and a 10s Time Limiter are configured to give the call a reasonable envelope.
- **Debezium snapshot race** — connectors must be registered *after* Hibernate creates the tables.
  The `debezium-init` one-shot container retries, but a hard-restart of Postgres may require
  running it again.
- **Kafka KRaft** — Cluster ID is a fixed 22-char base64 UUID in `docker-compose.yml`. Changing it
  requires clearing the `kafka-data` volume.
- **JPA `ddl-auto`** — Postgres uses `update`, H2 (local) uses `create-drop`; the Docker env
  overrides force the Postgres driver to be preferred when both drivers are on the classpath.

---

## Repository Layout

```
.
├── api-gateway/         Spring Cloud Gateway, JWT auth, lb:// routes
├── common-events/       Shared DTOs + Kafka topic constants
├── discovery-server/    Eureka
├── user-service/        Users + Postgres + Redis cache + Kafka consumer (chaos.events)
├── order-service/       Orders + Postgres + Feign(user) + Kafka producer (orders.events)
├── chaos-service/       Control plane: Redis rule store, Kafka publisher,
│                         CDC aggregator, backlog simulator, audit log
├── frontend/            React + Vite + Tailwind dashboard
├── docker/              Postgres init + Debezium connector JSONs + register script
├── monitoring/          Prometheus + provisioned Grafana dashboards
├── scripts/
│   ├── smoke-test.sh    End-to-end validation (macOS / Linux)
│   └── smoke-test.ps1   End-to-end validation (Windows PowerShell)
└── docker-compose.yml   16-container stack
```
