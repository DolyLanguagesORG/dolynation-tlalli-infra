#!/usr/bin/env bash
#
# Deploy del FRONTEND al entorno de desarrollo.
#
# Lo ejecuta el workflow `deploy-dev.yml` de `dolynation-tonatiuh-front` por SSH.
# Vive en el repo `infra` (no en el repo que resetea) para evitar que el
# `git reset --hard` sobrescriba este script mientras corre.
#
# El directorio por defecto es /srv/doly/dev/ en el servidor de despliegue.
#
# Flujo: pull de `develop` → `npm ci` si cambió el lock → `docker restart`
# → healthcheck. El contenedor corre `next dev` en watch y lee su `.env`
# montado, por eso basta el restart.
set -euo pipefail

ORG_DIR="${ORG_DIR:-/srv/doly/dev}"
REPO="${REPO:-$ORG_DIR/dolynation-tonatiuh-front}"
CONTAINER="${CONTAINER:-doly-dev-frontend}"
NODE_IMAGE="${NODE_IMAGE:-node:22-bookworm}"
HEALTH_URL="${HEALTH_URL:-http://localhost:57012/}"
LOCK_STAMP="${LOCK_STAMP:-/tmp/doly-dev-frontend-lock}"
BRANCH="${BRANCH:-develop}"

log() { echo "[deploy-dev-front] $*"; }

log "Pull de '$BRANCH' en $REPO"
cd "$REPO"
git fetch --prune origin

LOCAL="$(git rev-parse HEAD)"
REMOTE="$(git rev-parse "origin/$BRANCH")"
if [ "$LOCAL" != "$REMOTE" ]; then
  git reset --hard "origin/$BRANCH"
  git clean -fdq
  log "Actualizado $LOCAL -> $REMOTE"
else
  log "Sin cambios nuevos ($LOCAL)"
fi

LOCK_HASH="$(git log -1 --format=%H -- package-lock.json)"
PREV_HASH="$(cat "$LOCK_STAMP" 2>/dev/null || true)"
if [ -z "$PREV_HASH" ] || [ "$LOCK_HASH" != "$PREV_HASH" ] || [ ! -d "$REPO/node_modules" ]; then
  log "package-lock cambió o falta node_modules: npm ci en contenedor temporal"
  docker stop "$CONTAINER" >/dev/null 2>&1 || true
  docker run --rm -v "$REPO:/app" -w /app "$NODE_IMAGE" \
    sh -lc 'rm -rf .next && npm ci --no-audit --no-fund'
  echo "$LOCK_HASH" > "$LOCK_STAMP"
else
  log "package-lock sin cambios: no se reinstala"
fi

if docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q true; then
  log "Reiniciando $CONTAINER"
  docker restart "$CONTAINER"
else
  log "Iniciando $CONTAINER"
  docker start "$CONTAINER"
fi

log "Healthcheck $HEALTH_URL"
for i in $(seq 1 20); do
  sleep 3
  if curl -fsS "$HEALTH_URL" >/dev/null 2>&1; then
    log "OK tras $((i * 3))s"
    exit 0
  fi
done

log "ERROR: healthcheck falló tras 60s"
docker logs --tail 40 "$CONTAINER" 2>&1 || true
exit 1
