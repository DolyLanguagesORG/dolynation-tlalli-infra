-- Migración incremental idempotente: MFA (TOTP + códigos de respaldo) y control de multisesiones.
-- Permite actualizar bases existentes (ej. staging) sin recrear el volumen ni perder datos.

ALTER TABLE users
  ADD COLUMN IF NOT EXISTS token_version INTEGER NOT NULL DEFAULT 1;

ALTER TABLE users
  ADD COLUMN IF NOT EXISTS mfa_enabled BOOLEAN NOT NULL DEFAULT FALSE;

ALTER TABLE users
  ADD COLUMN IF NOT EXISTS mfa_secret_encrypted TEXT;

ALTER TABLE users
  ADD COLUMN IF NOT EXISTS mfa_enabled_at TIMESTAMP;

ALTER TABLE auth_access_tokens
  ADD COLUMN IF NOT EXISTS ip_address VARCHAR(64);

ALTER TABLE auth_access_tokens
  ADD COLUMN IF NOT EXISTS user_agent VARCHAR(512);

ALTER TABLE auth_access_tokens
  ADD COLUMN IF NOT EXISTS device_label VARCHAR(120);

CREATE INDEX IF NOT EXISTS idx_auth_access_tokens_tokenable_active
  ON auth_access_tokens(tokenable_id)
  WHERE deleted_at IS NULL;

CREATE TABLE IF NOT EXISTS user_mfa_backup_codes (
  id SERIAL PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  code_hash VARCHAR(64) NOT NULL,
  used_at TIMESTAMP,
  created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_user_mfa_backup_codes_user_id
  ON user_mfa_backup_codes(user_id);

CREATE UNIQUE INDEX IF NOT EXISTS uq_user_mfa_backup_codes_user_hash
  ON user_mfa_backup_codes(user_id, code_hash);
