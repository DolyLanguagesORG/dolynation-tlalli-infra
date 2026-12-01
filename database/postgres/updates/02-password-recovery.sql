-- Migración incremental idempotente: recuperación de contraseña multi-canal
-- (pregunta secreta + verificación telefónica y OTP por SMS o llamada de voz).

ALTER TABLE users
  ADD COLUMN IF NOT EXISTS security_question VARCHAR(80);

ALTER TABLE users
  ADD COLUMN IF NOT EXISTS security_answer_hash VARCHAR(255);

ALTER TABLE users
  ADD COLUMN IF NOT EXISTS security_question_updated_at TIMESTAMP;

ALTER TABLE users
  ADD COLUMN IF NOT EXISTS phone_e164 VARCHAR(20);

ALTER TABLE users
  ADD COLUMN IF NOT EXISTS phone_verified_at TIMESTAMP;

CREATE INDEX IF NOT EXISTS idx_users_phone_e164
  ON users(phone_e164)
  WHERE phone_e164 IS NOT NULL;

CREATE TABLE IF NOT EXISTS auth_recovery_otps (
  id SERIAL PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  purpose VARCHAR(30) NOT NULL CHECK (purpose IN ('phone_verify', 'password_reset')),
  channel VARCHAR(20) NOT NULL CHECK (channel IN ('sms', 'voice')),
  target_phone_e164 VARCHAR(20) NOT NULL,
  code_hash VARCHAR(64) NOT NULL,
  provider VARCHAR(20) NOT NULL DEFAULT 'mock',
  provider_ref VARCHAR(120),
  attempts INTEGER NOT NULL DEFAULT 0,
  max_attempts INTEGER NOT NULL DEFAULT 5,
  expires_at TIMESTAMP NOT NULL,
  consumed_at TIMESTAMP,
  created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_auth_recovery_otps_user_purpose
  ON auth_recovery_otps(user_id, purpose, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_auth_recovery_otps_expires_at
  ON auth_recovery_otps(expires_at);
