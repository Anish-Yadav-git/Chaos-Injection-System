#!/usr/bin/env bash
# Smoke test for the event-driven chaos-engineering stack (macOS / Linux).
# Hits services directly (not via gateway) to avoid the localhost-routes issue.
set -euo pipefail

GREEN='\033[0;32m'
CYAN='\033[0;36m'
RED='\033[0;31m'
NC='\033[0m' # No Color

hit() {
  local method="$1" url="$2" body="${3:-}"
  if [ -n "$body" ]; then
    curl -s -X "$method" "$url" -H "Content-Type: application/json" -d "$body" --connect-timeout 10 --max-time 15 || echo "ERROR on $method $url"
  else
    curl -s -X "$method" "$url" --connect-timeout 10 --max-time 15 || echo "ERROR on $method $url"
  fi
}

stamp=$(date +%s)
email="alice.smoke.${stamp}@example.com"

echo ""
echo -e "${CYAN}========== 1. Create a user ($email) ==========${NC}"
user_body="{\"name\":\"Alice Smoke $stamp\",\"email\":\"$email\"}"
user_resp=$(hit POST 'http://localhost:8081/api/users' "$user_body")
echo "$user_resp" | python3 -m json.tool 2>/dev/null || echo "$user_resp"
userId=$(echo "$user_resp" | python3 -c "import sys,json; print(json.load(sys.stdin).get('id',''))" 2>/dev/null || echo "")
if [ -z "$userId" ]; then
  echo -e "${RED}Aborting: no user id returned${NC}"
  exit 1
fi

echo ""
echo -e "${CYAN}========== 2. Create an order for userId=$userId ==========${NC}"
order_body="{\"userId\":$userId,\"product\":\"Smoke Widget\",\"quantity\":2,\"price\":19.99}"
hit POST 'http://localhost:8082/api/orders' "$order_body" | python3 -m json.tool 2>/dev/null || true

echo ""
echo -e "${CYAN}========== 3. Inject chaos rule (latency on user-service) ==========${NC}"
rule_body='{"service":"user-service","type":"latency","enabled":true,"latencyMs":300,"failureRate":0,"ttlSeconds":60}'
hit POST 'http://localhost:8083/chaos/inject' "$rule_body" | python3 -m json.tool 2>/dev/null || true

echo ""
echo -e "${CYAN}========== 4. Current chaos rules (from Redis via chaos-service) ==========${NC}"
hit GET 'http://localhost:8083/chaos/rules' | python3 -m json.tool 2>/dev/null || true

echo ""
echo -e "${CYAN}========== 5. Wait 5s for Kafka + CDC to propagate ==========${NC}"
sleep 5

echo ""
echo -e "${CYAN}========== 6. CDC stats ==========${NC}"
hit GET 'http://localhost:8083/chaos/cdc/stats' | python3 -m json.tool 2>/dev/null || true

echo ""
echo -e "${CYAN}========== 7. Kafka topics ==========${NC}"
docker exec chaos-kafka /usr/bin/kafka-topics --bootstrap-server kafka:9092 --list 2>&1 | sort || true

echo ""
echo -e "${CYAN}========== 8. Messages on orders.events ==========${NC}"
docker exec chaos-kafka /usr/bin/kafka-console-consumer --bootstrap-server kafka:9092 --topic orders.events --from-beginning --timeout-ms 4000 --max-messages 5 2>&1 || true

echo ""
echo -e "${CYAN}========== 9. Messages on cdc.public.orders ==========${NC}"
docker exec chaos-kafka /usr/bin/kafka-console-consumer --bootstrap-server kafka:9092 --topic cdc.public.orders --from-beginning --timeout-ms 4000 --max-messages 5 2>&1 || true

echo ""
echo -e "${CYAN}========== 10. Messages on cdc.public.users ==========${NC}"
docker exec chaos-kafka /usr/bin/kafka-console-consumer --bootstrap-server kafka:9092 --topic cdc.public.users --from-beginning --timeout-ms 4000 --max-messages 5 2>&1 || true

echo ""
echo -e "${CYAN}========== 11. Messages on chaos.events ==========${NC}"
docker exec chaos-kafka /usr/bin/kafka-console-consumer --bootstrap-server kafka:9092 --topic chaos.events --from-beginning --timeout-ms 4000 --max-messages 5 2>&1 || true

echo ""
echo -e "${CYAN}========== 12. Chaos audit log ==========${NC}"
hit GET 'http://localhost:8083/chaos/audit' | python3 -m json.tool 2>/dev/null || true

echo ""
echo -e "${CYAN}========== 13. Redis: chaos rule keys ==========${NC}"
docker exec chaos-redis redis-cli KEYS 'chaos:*' || true

echo ""
echo -e "${CYAN}========== 14. Zipkin services ==========${NC}"
hit GET 'http://localhost:9411/api/v2/services' | python3 -m json.tool 2>/dev/null || true

echo ""
echo -e "${GREEN}========== SMOKE TEST COMPLETE ==========${NC}"
