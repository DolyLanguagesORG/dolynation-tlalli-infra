# Infrastructure — `dolynation-tlalli-infra` (`v0.24.0`)

Servicios dockerizados para DolyNation: PostgreSQL 15 en local/test/ambientes,
despliegue por imagen inmutable (GHCR) de app y landing estática, scripts de
smoke y respaldo, y el **schema SQL completo (24 tablas)** como fuente de
verdad de la base de datos.

> Este repositorio no contiene el código fuente del backend, frontend ni
> landing: orquesta sus contenedores, manifiestos (`versions.yml`,
> `versions-site.yml`), paridad Drizzle/SQL y despliegues.

## Archivos principales

```
.
├── docker-compose.test.yml    # Postgres standalone (tests + dev local)
├── docker-compose.dev.yml     # Stack de DESARROLLO (código montado, modo watch)
├── docker-compose.env.yml     # Stack de REHEARSAL / STAGING / PRODUCCION (por imagen)
├── docker-compose.site.yml    # Stack independiente para landing Astro (dolynation-tetl-landing)
├── docker-compose.prod.yml    # Histórico / legado
├── versions.yml               # Manifiesto de versiones de la app (back, front, infra, docs)
├── versions-site.yml          # Manifiesto de versiones de la landing pública
├── scripts/
│   ├── apply-schema.sh          # Verifica hash SHA-256 de 01-init.sql y protege datos existentes
│   ├── backup-db.sh             # Respaldo pg_dump -Fc con umask 077 (0600) y rotación
│   ├── check-schema-parity.mjs  # Verifica paridad exacta entre Drizzle (schema.ts) y PostgreSQL
│   ├── deploy-dev-back.sh       # Autodespliegue backend en desarrollo
│   ├── deploy-dev-front.sh      # Autodespliegue frontend en desarrollo
│   ├── deploy-dev-landing.sh    # Autodespliegue landing en desarrollo
│   ├── deploy-env.sh            # Despliegue por imagen de rehearsal / staging / producción
│   ├── deploy-site.sh           # Despliegue independiente de la landing pública
│   ├── release-guard.sh         # Guardas de promoción de releases y rc-*
│   ├── smoke-test.sh            # Verifica contrato de la app (/health, /version, proxy BFF, login)
│   ├── smoke-site.sh            # Verifica contrato HTTP de la landing pública
│   ├── smoke-live.sh            # Smoke end-to-end contra ambiente desplegado
│   └── status-summary.sh        # Resumen operativo de estado
├── .env.example
└── database/
    └── postgres/
        ├── 01-init.sql                    # Schema completo (24 tablas activas)
        └── updates/
            ├── 01-mfa-and-sessions.sql    # Migración incremental idempotente (MFA + sesiones)
            └── 02-password-recovery.sql   # Migración incremental idempotente (recuperación multi-canal)
```

## Los ambientes

| Ambiente | Directorio | Puertos app | Cómo se despliega |
| --- | --- | --- | --- |
| Desarrollo | `/srv/doly/dev` | 57010-57012 | Código montado, modo watch |
| Rehearsal | `/srv/doly/rehearsal` | 57040-57042 | **Por imagen** (`versions.yml`) |
| Staging | `/srv/doly/staging` | 57020-57022 | **Por imagen** (`versions.yml`) |
| Producción | `/srv/doly/prod` | 57030-57032 | **Por imagen** (`versions.yml`) |

Rehearsal, staging y producción comparten el **mismo** `docker-compose.env.yml`,
parametrizado por puertos e imágenes inmutables en GHCR (el servidor nunca
compila). La landing estática (`dolynation-tetl-landing`) utiliza su propio
manifiesto `versions-site.yml` y `docker-compose.site.yml`.

## Levantar Postgres para desarrollo / tests

```bash
docker compose -f docker-compose.test.yml up -d
```

El contenedor expone Postgres en `localhost:57000` (puerto host) →
`5432` (puerto container). El schema se aplica automáticamente al primer
arranque desde `01-init.sql`.

Variables en [`.env.example`](./.env.example):

```env
DB_USER=postgres
DB_PASSWORD=postgres
DB_DATABASE=dolynglish_test
DB_PORT=57000
```

## Desplegar la app (`staging` / `rehearsal` / `producción`) y la landing

El despliegue de la app lo ejecuta `scripts/deploy-env.sh`, leyendo
`versions.yml` y descargando por **SHA** las imágenes compiladas desde GHCR:

```bash
# En el servidor, con el .env del ambiente ya escrito por el workflow:
COMPOSE_PROJECT_NAME=doly-staging \
DB_HOST_PORT=57020 BACKEND_HOST_PORT=57021 FRONTEND_HOST_PORT=57022 \
  bash scripts/deploy-env.sh
```

Ejemplo de formato de manifiesto (`versions.yml`):

```yaml
project: dolynation
app_version: 2.3.0
repositories:
  dolynation-atl-back:
    version: 1.2.1
    tag: v1.2.1
    commit: <sha-del-commit>
  dolynation-tonatiuh-front:
    version: 2.3.0
    tag: v2.3.0
    commit: <sha-del-commit>
```

La landing pública se despliega aparte leyendo `versions-site.yml` con
`scripts/deploy-site.sh` y se valida con `scripts/smoke-site.sh`.

### Rollback

Cambiar la etiqueta SHA o promover la versión anterior en `deploy-env.sh`:

```bash
COMPOSE_PROJECT_NAME=doly-staging IMAGE_TAG=<sha-anterior> \
  bash scripts/deploy-env.sh
```

### Smoke tests y paridad

```bash
bash scripts/smoke-test.sh <url-api> <url-frontend> <version-esperada>
bash scripts/smoke-site.sh <url-landing> <version-sitio>
bash scripts/smoke-live.sh <url-base-api>
node scripts/check-schema-parity.mjs ../dolynation-atl-back/src/database/drizzle/schema.ts
```

Todos los scripts devuelven código distinto de cero si cualquier comprobación falla.

## Respaldos de base de datos

`scripts/backup-db.sh` ejecuta `pg_dump -Fc` dentro del contenedor PostgreSQL con
`umask 077` (permisos `0600`) y rotación por antigüedad (`RETENTION_DAYS`, por
defecto `14` días):

```bash
POSTGRES_CONTAINER=doly-prod-db BACKUP_DIR=/var/backups/dolynglish ./scripts/backup-db.sh
```

## Verificar en local

```bash
docker compose -f docker-compose.test.yml ps
docker exec -it dolynglish_postgres psql -U postgres -d dolynglish_test -c "\dt"
docker compose -f docker-compose.test.yml logs -f postgres
```

## Schema SQL (`24 tablas`, `301 columnas`)

La definición base completa vive en
[`database/postgres/01-init.sql`](./database/postgres/01-init.sql) (24 tablas
validadas automáticamente en `ci-infra.yml` junto a la paridad exacta con
Drizzle ORM mediante `scripts/check-schema-parity.mjs`).

> **Este repo es el dueño del schema.** El CI del backend
> (`dolynation-atl-back`) hace checkout de este repositorio para aplicar
> `01-init.sql` en sus tests E2E y en `openapi-guard`.

### Cómo opera `scripts/apply-schema.sh` y la carpeta `updates/`

Postgres solo ejecuta `/docker-entrypoint-initdb.d/` cuando el volumen está
vacío. Por ello `scripts/apply-schema.sh` calcula el hash SHA-256 de `01-init.sql`
y lo compara con `schema_metadata`:

| Situación | Qué hace `apply-schema.sh` |
| --- | --- |
| El schema no cambió | No toca la base (caso normal en cada deploy) |
| El schema cambió y la base **no** tiene datos (`FORCE=1` en pruebas) | Recrea el contenedor/volumen y aplica `01-init.sql` completo (verificando las 24 tablas) |
| El schema cambió y la base **sí** tiene datos (`users > 0`, `FORCE != 1`) | **Se detiene sin borrar datos** para aplicar una migración incremental |

Para actualizar ambientes existentes con datos sin perder información ni recrear
el volumen, existe la carpeta incremental:

- [`database/postgres/updates/01-mfa-and-sessions.sql`](./database/postgres/updates/01-mfa-and-sessions.sql): migración incremental **idempotente** (`IF NOT EXISTS`) que añade `token_version` y campos MFA en `users`, metadatos de dispositivo en `auth_access_tokens` y la tabla `user_mfa_backup_codes`.
- [`database/postgres/updates/02-password-recovery.sql`](./database/postgres/updates/02-password-recovery.sql): migración incremental **idempotente** (`IF NOT EXISTS`) que añade campos de pregunta secreta y teléfono verificado en `users` más la tabla `auth_recovery_otps`.

Convenciones completas en
[`conventions/database.md`](https://github.com/DolyLanguagesORG/dolynation-ehecatl-docs/blob/develop/conventions/database.md)
y el diccionario de 24 tablas en
[`diccionario-de-datos.md`](https://github.com/DolyLanguagesORG/dolynation-ehecatl-docs/blob/develop/diagrams/diccionario-de-datos.md).
