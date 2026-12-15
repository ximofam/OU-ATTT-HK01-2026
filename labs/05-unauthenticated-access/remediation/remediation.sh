#!/usr/bin/env bash
set -euo pipefail

REMEDIATION_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${REMEDIATION_DIR}/../../.." && pwd)"
UPSTREAM_ROOT="${REPO_ROOT}/.runtime/crapi"
ACTION="${1:-help}"

usage() {
  printf '%s\n' \
    'Usage: bash labs/05-unauthenticated-access/remediation/remediation.sh {up-lite|apply|revert|status|diff}' \
    '  up-lite Start crAPI services needed for LAB-05 (skips chromadb/chatbot and --compatibility caps)' \
    '  apply   Mount LAB-05 two-layer remediation into crapi-workshop and wait until healthy' \
    '  revert  Restore original vulnerable crapi-workshop container (remove bind mounts)' \
    '  status  Show whether crapi-workshop is currently VULNERABLE or PATCHED' \
    '  diff    Show code diff between upstream crAPI and LAB-05 remediation files'
}

require_crapi() {
  [[ -f "${UPSTREAM_ROOT}/deploy/docker/docker-compose.yml" ]] || {
    echo 'crAPI checkout missing; run: bash scripts/crapi.sh up' >&2
    exit 1
  }
}

compose_args() {
  local args=(-f docker-compose.yml)
  if [[ "${CRAPI_MINIMAL:-0}" == "1" ]] && [[ -f "${UPSTREAM_ROOT}/deploy/docker/docker-compose.minimal.yml" ]]; then
    args+=(-f docker-compose.minimal.yml)
  fi
  printf '%s\n' "${args[@]}"
}

wait_for_workshop_healthy() {
  echo 'Waiting for crapi-workshop to become healthy...'
  local i
  for i in $(seq 1 45); do
    local state
    state="$(docker inspect --format='{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' crapi-workshop 2>/dev/null || echo 'missing')"
    if [[ "${state}" == "healthy" ]]; then
      echo "crapi-workshop is healthy."
      return 0
    fi
    sleep 2
  done
  echo 'Timed out waiting for crapi-workshop to become healthy. Check: docker logs crapi-workshop' >&2
  return 1
}

refresh_web_gateway() {
  # Nginx in crapi-web caches upstream container IP at startup; restart to re-resolve crapi-workshop.
  if docker ps --format '{{.Names}}' | grep -qx 'crapi-web'; then
    echo 'Refreshing crapi-web gateway to pick up crapi-workshop IP...'
    docker restart crapi-web >/dev/null
    local i
    for i in $(seq 1 25); do
      if curl -sf http://127.0.0.1:8888/health >/dev/null 2>&1; then
        echo 'crapi-web gateway is ready at http://127.0.0.1:8888.'
        return 0
      fi
      sleep 1
    done
  fi
}

apply_fix() {
  require_crapi
  local args=()
  while IFS= read -r line; do
    args+=("${line}")
  done < <(compose_args)
  args+=(-f "${REMEDIATION_DIR}/docker-compose.fix.yml")

  (
    cd -- "${UPSTREAM_ROOT}/deploy/docker"
    LAB05_REMEDIATION_DIR="${REMEDIATION_DIR}" LISTEN_IP=127.0.0.1 \
      docker compose "${args[@]}" up -d --no-deps --force-recreate crapi-workshop
  )
  wait_for_workshop_healthy
  refresh_web_gateway
  echo 'LAB-05 remediation APPLIED (crapi-workshop is now PATCHED).'
}

revert_fix() {
  require_crapi
  local args=()
  while IFS= read -r line; do
    args+=("${line}")
  done < <(compose_args)

  (
    cd -- "${UPSTREAM_ROOT}/deploy/docker"
    LISTEN_IP=127.0.0.1 \
      docker compose "${args[@]}" up -d --no-deps --force-recreate crapi-workshop
  )
  wait_for_workshop_healthy
  refresh_web_gateway
  echo 'LAB-05 remediation REVERTED (crapi-workshop is back to original VULNERABLE state).'
}

show_status() {
  local state
  state="$(docker inspect --format='{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' crapi-workshop 2>/dev/null || echo 'not running')"
  echo "crapi-workshop container: ${state}"
  if docker exec crapi-workshop grep -q "CustomJWTAuthentication" /app/crapi_site/settings.py 2>/dev/null; then
    echo "LAB-05 mode: PATCHED (Deny-by-Default DRF auth + @jwt_auth_required active)"
  else
    echo "LAB-05 mode: VULNERABLE (original upstream crAPI)"
  fi
}

show_diff() {
  require_crapi
  local rel
  for rel in "crapi/shop/views.py" "crapi_site/settings.py" "utils/jwt.py"; do
    echo "================================================================"
    echo "DIFF: services/workshop/${rel}"
    echo "================================================================"
    diff -u "${UPSTREAM_ROOT}/services/workshop/${rel}" "${REMEDIATION_DIR}/${rel}" || true
  done
}

up_lite() {
  if [[ ! -f "${UPSTREAM_ROOT}/deploy/docker/docker-compose.yml" ]]; then
    bash "${REPO_ROOT}/scripts/crapi.sh" setup
  fi
  (
    cd -- "${UPSTREAM_ROOT}/deploy/docker"
    LISTEN_IP=127.0.0.1 docker compose -f docker-compose.yml up -d \
      postgresdb mongodb mailhog api.mypremiumdealership.com \
      crapi-identity crapi-community crapi-workshop crapi-web
  )
  wait_for_workshop_healthy
  refresh_web_gateway
  echo 'crAPI LAB-05 services are up at http://127.0.0.1:8888.'
}

case "${ACTION}" in
  up-lite)
    up_lite
    ;;
  apply)
    apply_fix
    ;;
  revert)
    revert_fix
    ;;
  status)
    show_status
    ;;
  diff)
    show_diff
    ;;
  help|-h|--help)
    usage
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac

