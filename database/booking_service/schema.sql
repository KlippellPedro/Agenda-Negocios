-- ============================================================================
--  BOOKING SERVICE  —  banco: booking_db  (PostgreSQL 16)
--
--  Fonte da verdade do schema (igual ao Auth: "schema.sql manda", sem ORM-first).
--  Tabelas: slots, bookings — espelham exatamente os models SQLAlchemy.
--  Segurança: RLS por tenant_id (defesa em profundidade, junto do filtro na app).
--
--  Referências CROSS-SERVICE (sem FK): tenant_id -> auth_db.tenants.id,
--  professional_id -> auth_db.users.id, client_id -> patient_db.clients.id.
-- ============================================================================
CREATE EXTENSION IF NOT EXISTS "pgcrypto";   -- gen_random_uuid()

-- ----------------------------------------------------------------------------
-- ROLE da aplicação (NÃO-superusuária) — é sobre ela que o RLS atua.
--   O RLS é IGNORADO para superusuários e para o DONO da tabela. Este script
--   roda como 'postgres' (superusuário/dono), então a APP precisa conectar com
--   uma role comum para o RLS valer de verdade. A app usa 'booking_app'.
--   (senha de DEV — em produção, usar secret gerenciado / init via script .sh)
-- ----------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'booking_app') THEN
    CREATE ROLE booking_app LOGIN PASSWORD 'booking_app_pw';
  END IF;
END
$$;

-- ----------------------------------------------------------------------------
-- SLOTS (janela de horário disponibilizada por um profissional)
-- ----------------------------------------------------------------------------
CREATE TABLE slots (
    id              UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id       UUID        NOT NULL,            -- REF LÓGICA -> auth_db.tenants.id
    professional_id UUID        NOT NULL,            -- REF LÓGICA -> auth_db.users.id
    start_time      TIMESTAMPTZ NOT NULL,
    end_time        TIMESTAMPTZ NOT NULL,
    status          TEXT        NOT NULL DEFAULT 'available'
                    CHECK (status IN ('available','booked','blocked')),
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT chk_slot_time CHECK (end_time > start_time)
);
CREATE INDEX idx_slots_tenant ON slots(tenant_id, start_time);

-- ----------------------------------------------------------------------------
-- BOOKINGS (reserva de um slot por um cliente)
-- ----------------------------------------------------------------------------
CREATE TABLE bookings (
    id          UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id   UUID        NOT NULL,                -- REF LÓGICA -> auth_db.tenants.id
    slot_id     UUID        NOT NULL REFERENCES slots(id) ON DELETE CASCADE,  -- FK interna
    client_id   UUID        NOT NULL,                -- REF LÓGICA -> patient_db.clients.id
    status      TEXT        NOT NULL DEFAULT 'confirmed'
                CHECK (status IN ('confirmed','cancelled','completed','no_show')),
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX idx_bookings_tenant ON bookings(tenant_id, created_at DESC);
CREATE INDEX idx_bookings_slot   ON bookings(slot_id);

-- ----------------------------------------------------------------------------
-- Privilégios da role da aplicação (sem direitos de dono → RLS se aplica a ela)
-- ----------------------------------------------------------------------------
GRANT USAGE ON SCHEMA public TO booking_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON slots, bookings TO booking_app;

-- ----------------------------------------------------------------------------
-- ROW LEVEL SECURITY (isolamento por tenant)
--   A app roda, por requisição:  SELECT set_config('app.current_tenant', '<uuid>', true)
--   (em app/tenant.py). As políticas comparam tenant_id com esse GUC.
--     USING      -> SELECT / UPDATE / DELETE (linhas visíveis)
--     WITH CHECK -> INSERT / UPDATE (impede gravar para outro tenant)
-- ----------------------------------------------------------------------------
ALTER TABLE slots    ENABLE ROW LEVEL SECURITY;
ALTER TABLE bookings ENABLE ROW LEVEL SECURITY;

CREATE POLICY tenant_isolation ON slots
    USING (tenant_id = current_setting('app.current_tenant', true)::uuid)
    WITH CHECK (tenant_id = current_setting('app.current_tenant', true)::uuid);

CREATE POLICY tenant_isolation ON bookings
    USING (tenant_id = current_setting('app.current_tenant', true)::uuid)
    WITH CHECK (tenant_id = current_setting('app.current_tenant', true)::uuid);
