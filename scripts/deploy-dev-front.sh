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
# Flujo: pull de `develop` → detener contenedor → `npm ci` si cambió el lock →
# compilar build `standalone` con `.env` (precache real de Serwist y sin HMR
# WebSocket/reactDebugChannel que bloquea hidratación offline en `next dev`) →
# iniciar contenedor → healthcheck + verificación de `/version` y `/serwist/sw.js`.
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
NEED_INSTALL=0
if [ -z "$PREV_HASH" ] || [ "$LOCK_HASH" != "$PREV_HASH" ] || [ ! -d "$REPO/node_modules" ]; then
  NEED_INSTALL=1
fi

log "Deteniendo $CONTAINER antes de compilar standalone"
docker stop "$CONTAINER" >/dev/null 2>&1 || true

log "Compilando frontend standalone en contenedor temporal (npm ci=$NEED_INSTALL)"
docker run --rm -v "$REPO:/app" -w /app -e NEED_INSTALL="$NEED_INSTALL" "$NODE_IMAGE" \
  sh -lc '
    set -eu
    if [ "$NEED_INSTALL" = "1" ]; then
      npm ci --include=dev --no-audit --no-fund
    fi
    set -a
    [ -f /app/.env ] && . /app/.env
    set +a
    rm -rf .next
    NEXT_TELEMETRY_DISABLED=1 npm run build
    rm -rf .next/standalone/.next/static .next/standalone/public
    mkdir -p .next/standalone/public
    cp -r public/. .next/standalone/public/
    cp -r .next/static .next/standalone/.next/static
  '
if [ "$NEED_INSTALL" = "1" ]; then
  echo "$LOCK_HASH" > "$LOCK_STAMP"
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
    VERSION_INFO="$(curl -fsS http://localhost:57012/version 2>/dev/null || true)"
    log "Version activa: ${VERSION_INFO:-desconocida}"
    SW_BYTES="$(curl -fsS http://localhost:57012/serwist/sw.js 2>/dev/null | wc -c || echo 0)"
    log "Service Worker /serwist/sw.js: ${SW_BYTES} bytes"
    if [ "$SW_BYTES" -le 0 ]; then
      log "ADVERTENCIA: /serwist/sw.js devolvio 0 bytes"
    fi
    exit 0
  fi
done

log "ERROR: healthcheck falló tras 60s"
docker logs --tail 40 "$CONTAINER" 2>&1 || true
exit 1
