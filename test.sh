#!/usr/bin/env bash
# test.sh — Verifies key-auth + ACL access control across dev/sit environments.
#
# Each consumer key is tested against both /dev/* and /sit/* routes.
# Expected HTTP status codes:
#
#   Token           /dev/*   /sit/*
#   dev-api-key      200      403
#   sit-api-key      403      200
#   admin-api-key    200      200
#   (no key)         401      401
set -uo pipefail

KONG="http://localhost:8000"

GREEN='\033[0;32m'
RED='\033[0;31m'
CYAN='\033[0;36m'
BOLD='\033[1m'
RESET='\033[0m'

PASS_COUNT=0
FAIL_COUNT=0

sep() { printf '%s\n' "────────────────────────────────────────────────────────────────"; }

# check <label> <path> <key_or_empty> <expected_http_status>
check() {
  local label="$1" path="$2" key="$3" expected="$4"
  local url="${KONG}${path}"

  if [[ -n "$key" ]]; then
    status=$(curl -s -o /dev/null -w "%{http_code}" -H "x-api-key: ${key}" "${url}" || echo "000")
  else
    status=$(curl -s -o /dev/null -w "%{http_code}" "${url}" || echo "000")
  fi

  local key_display="${key:-<no key>}"
  if [[ "$status" == "$expected" ]]; then
    printf "  ${GREEN}PASS${RESET}  %-35s  key=%-20s  → %s\n" "$path" "$key_display" "$status"
    (( PASS_COUNT++ )) || true
  else
    printf "  ${RED}FAIL${RESET}  %-35s  key=%-20s  → %s (expected %s)\n" \
      "$path" "$key_display" "$status" "$expected"
    (( FAIL_COUNT++ )) || true
  fi
}

# ── Wait for Kong ─────────────────────────────────────────────────────────────

echo
printf "${BOLD}Waiting for Kong...${RESET} "
for i in $(seq 1 30); do
  if curl -sf http://localhost:8001/status > /dev/null 2>&1; then
    echo "ready."
    break
  fi
  printf "."
  sleep 2
  if [[ $i -eq 30 ]]; then echo; echo "Kong did not start in time."; exit 1; fi
done

# ── Tests ─────────────────────────────────────────────────────────────────────

echo
sep
printf "${BOLD}Kong DB-less — key-auth + ACL access control matrix${RESET}\n"
sep

echo
printf "${CYAN}${BOLD}consumer-dev (group: dev) — allowed on /dev/*, blocked on /sit/*${RESET}\n"
check "dev key → /dev/service-a"  "/dev/v1/service-a"  "dev-api-key-123"    "200"
check "dev key → /sit/service-a"  "/sit/v1/service-a"  "dev-api-key-123"    "403"
check "dev key → /dev/service-b"  "/dev/v1/service-b"  "dev-api-key-123"    "200"
check "dev key → /sit/service-b"  "/sit/v1/service-b"  "dev-api-key-123"    "403"

echo
printf "${CYAN}${BOLD}consumer-sit (group: sit) — allowed on /sit/*, blocked on /dev/*${RESET}\n"
check "sit key → /dev/service-a"  "/dev/v1/service-a"  "sit-api-key-123"    "403"
check "sit key → /sit/service-a"  "/sit/v1/service-a"  "sit-api-key-123"    "200"
check "sit key → /dev/service-b"  "/dev/v1/service-b"  "sit-api-key-123"    "403"
check "sit key → /sit/service-b"  "/sit/v1/service-b"  "sit-api-key-123"    "200"

echo
printf "${CYAN}${BOLD}consumer-admin (groups: dev + sit) — allowed everywhere${RESET}\n"
check "admin key → /dev/service-a" "/dev/v1/service-a" "admin-api-key-123"  "200"
check "admin key → /sit/service-a" "/sit/v1/service-a" "admin-api-key-123"  "200"
check "admin key → /dev/service-b" "/dev/v1/service-b" "admin-api-key-123"  "200"
check "admin key → /sit/service-b" "/sit/v1/service-b" "admin-api-key-123"  "200"

echo
printf "${CYAN}${BOLD}no key — all routes return 401${RESET}\n"
check "no key → /dev/service-a"   "/dev/v1/service-a"  ""                   "401"
check "no key → /sit/service-a"   "/sit/v1/service-a"  ""                   "401"
check "no key → /dev/service-b"   "/dev/v1/service-b"  ""                   "401"
check "no key → /sit/service-b"   "/sit/v1/service-b"  ""                   "401"

# ── Summary ───────────────────────────────────────────────────────────────────

echo
sep
printf "${BOLD}SUMMARY${RESET}\n"
sep
printf "\n"
printf "  %-22s  %-14s  %-14s\n" "Token" "/dev/*" "/sit/*"
printf "  %-22s  %-14s  %-14s\n" "──────────────────────" "──────────────" "──────────────"
printf "  %-22s  %-14s  %-14s\n" "dev-api-key-123"   "200 (allow)"  "403 (deny)"
printf "  %-22s  %-14s  %-14s\n" "sit-api-key-123"   "403 (deny)"   "200 (allow)"
printf "  %-22s  %-14s  %-14s\n" "admin-api-key-123" "200 (allow)"  "200 (allow)"
printf "  %-22s  %-14s  %-14s\n" "<no key>"          "401 (unauth)" "401 (unauth)"
printf "\n"

if [[ $FAIL_COUNT -eq 0 ]]; then
  printf "  ${GREEN}All ${PASS_COUNT} tests passed.${RESET}\n"
else
  printf "  ${GREEN}${PASS_COUNT} passed${RESET}  ${RED}${FAIL_COUNT} failed${RESET}\n"
fi
sep
echo
