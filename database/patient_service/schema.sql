-- ============================================================================
--  PATIENT SERVICE  —  banco: patient_db  (PostgreSQL 14+)
--
--  Dono de: clients (FICHA do cliente, SEM credenciais), record_templates,
--           prescricoes_evolucoes.
--  >>> O login/senha do cliente NÃO ficam aqui — moram no Auth (client_credentials).
--      Aqui é só a ficha clínica e os dados de contato. <<<
--
--  Referências CROSS-SERVICE (sem FK):
--    tenant_id        -> auth_db.tenants.id
--    niche_slug       -> auth_db.niches.slug   (string estável; vem em X-Niche)
--    professional_id  -> auth_db.users.id
--    created_by       -> auth_db.users.id
--    appointment_id   -> booking_db.appointments.id
--  Referências INTERNAS (FK real, mesmo banco):
--    prescricoes_evolucoes.client_id   -> clients.id
--    prescricoes_evolucoes.template_id -> record_templates.id
--
--  RLS ATIVA: SET app.current_tenant = '<X-Tenant-Id>' por request.
-- ============================================================================
CREATE EXTENSION IF NOT EXISTS "pgcrypto";
-- Opcional: valida JSONB contra JSON Schema dentro do banco.
-- CREATE EXTENSION IF NOT EXISTS "pg_jsonschema";

CREATE OR REPLACE FUNCTION set_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = now();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- ----------------------------------------------------------------------------
-- CLIENTS (ficha do cliente final — SEM password_hash; login fica no Auth)
--   clients.id é o ID CANÔNICO do cliente; o Auth referencia este id em
--   client_credentials.client_id quando o cliente ativa o portal.
-- ----------------------------------------------------------------------------
CREATE TABLE clients (
    id           UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id    UUID        NOT NULL,                 -- REF LÓGICA -> auth_db.tenants.id
    name         TEXT        NOT NULL,
    email        TEXT,                                 -- e-mail de CONTATO (não é o de login)
    phone        TEXT,                                 -- canal WhatsApp
    birth_date   DATE,
    document     TEXT,                                 -- CPF
    profile      JSONB       NOT NULL DEFAULT '{}'::jsonb,  -- cadastro flexível por nicho
    notes        TEXT,                                 -- observações internas do profissional
    is_active    BOOLEAN     NOT NULL DEFAULT TRUE,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    deleted_at   TIMESTAMPTZ,
    CONSTRAINT uq_clients_tenant_email UNIQUE (tenant_id, email)
);
CREATE INDEX idx_clients_tenant ON clients(tenant_id);
CREATE INDEX idx_clients_phone  ON clients(tenant_id, phone);
CREATE TRIGGER trg_clients_updated BEFORE UPDATE ON clients
    FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- ----------------------------------------------------------------------------
-- RECORD_TEMPLATES (metadados — descrevem/validam o JSON por nicho)
--   niche_slug (texto) substitui o antigo niche_id: evita dependência de UUID
--   entre bancos e casa com o X-Niche injetado pelo Gateway.
--   tenant_id NULL = template padrão do nicho; preenchido = customização do tenant.
-- ----------------------------------------------------------------------------
CREATE TABLE record_templates (
    id           UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    niche_slug   TEXT        NOT NULL,                 -- REF LÓGICA -> auth_db.niches.slug
    tenant_id    UUID,                                 -- REF LÓGICA -> auth_db.tenants.id (NULL = padrão)
    code         TEXT        NOT NULL,                 -- 'diet_plan', 'workout_plan'...
    name         TEXT        NOT NULL,
    description  TEXT,
    json_schema  JSONB       NOT NULL DEFAULT '{}'::jsonb,  -- contrato do campo `dados`
    ui_schema    JSONB       NOT NULL DEFAULT '{}'::jsonb,  -- layout do form dinâmico
    version      INT         NOT NULL DEFAULT 1,
    is_active    BOOLEAN     NOT NULL DEFAULT TRUE,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX uq_template_global
    ON record_templates(niche_slug, code, version) WHERE tenant_id IS NULL;
CREATE UNIQUE INDEX uq_template_tenant
    ON record_templates(tenant_id, code, version) WHERE tenant_id IS NOT NULL;
CREATE TRIGGER trg_templates_updated BEFORE UPDATE ON record_templates
    FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- ----------------------------------------------------------------------------
-- PRESCRICOES_EVOLUCOES (a tabela híbrida — coração do sistema)
--   Colunas fixas (universais) + coluna `dados` JSONB (específico do nicho).
-- ----------------------------------------------------------------------------
CREATE TABLE prescricoes_evolucoes (
    id              UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id       UUID        NOT NULL,             -- REF LÓGICA -> auth_db.tenants.id
    client_id       UUID        NOT NULL REFERENCES clients(id) ON DELETE CASCADE,  -- FK interna
    professional_id UUID        NOT NULL,             -- REF LÓGICA -> auth_db.users.id
    appointment_id  UUID,                             -- REF LÓGICA -> booking_db.appointments.id
    template_id     UUID        REFERENCES record_templates(id),  -- FK interna
    record_type     TEXT        NOT NULL,             -- 'diet_plan' | 'workout_plan' | ...
    title           TEXT        NOT NULL,
    summary         TEXT,
    dados           JSONB       NOT NULL DEFAULT '{}'::jsonb,   -- conteúdo flexível por profissão
    attachments     JSONB       NOT NULL DEFAULT '[]'::jsonb,
    status          TEXT        NOT NULL DEFAULT 'active'
                    CHECK (status IN ('draft','active','archived')),
    valid_from        DATE,
    valid_until       DATE,
    visible_to_client BOOLEAN   NOT NULL DEFAULT TRUE,
    created_by      UUID,                             -- REF LÓGICA -> auth_db.users.id
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT chk_validity CHECK (valid_until IS NULL OR valid_from IS NULL OR valid_until >= valid_from)
);
CREATE INDEX idx_presc_tenant_client ON prescricoes_evolucoes(tenant_id, client_id, created_at DESC);
CREATE INDEX idx_presc_type          ON prescricoes_evolucoes(tenant_id, record_type);
CREATE INDEX idx_presc_dados_gin     ON prescricoes_evolucoes USING GIN (dados);  -- busca dentro do JSON
CREATE TRIGGER trg_presc_updated BEFORE UPDATE ON prescricoes_evolucoes
    FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- ----------------------------------------------------------------------------
-- ROW LEVEL SECURITY (isolamento por tenant)
-- ----------------------------------------------------------------------------
ALTER TABLE clients               ENABLE ROW LEVEL SECURITY;
ALTER TABLE prescricoes_evolucoes ENABLE ROW LEVEL SECURITY;
-- record_templates tem linhas globais (tenant_id NULL) + por tenant; a policy
-- deixa ver as globais E as do próprio tenant.
ALTER TABLE record_templates      ENABLE ROW LEVEL SECURITY;

CREATE POLICY tenant_isolation ON clients
    USING (tenant_id = current_setting('app.current_tenant', true)::uuid);
CREATE POLICY tenant_isolation ON prescricoes_evolucoes
    USING (tenant_id = current_setting('app.current_tenant', true)::uuid);
CREATE POLICY tenant_isolation ON record_templates
    USING (tenant_id IS NULL OR tenant_id = current_setting('app.current_tenant', true)::uuid);

-- ----------------------------------------------------------------------------
-- SEEDS (templates padrão por nicho — agora referenciados por SLUG, sem UUID cross-DB)
-- ----------------------------------------------------------------------------
INSERT INTO record_templates (niche_slug, tenant_id, code, name, json_schema) VALUES
('nutricionista', NULL, 'diet_plan', 'Plano Alimentar',
 '{
    "type": "object",
    "required": ["calorias_diarias", "refeicoes"],
    "properties": {
      "calorias_diarias": { "type": "integer", "minimum": 0 },
      "refeicoes": {
        "type": "array",
        "items": {
          "type": "object",
          "properties": {
            "horario": { "type": "string" },
            "nome":    { "type": "string" },
            "itens":   { "type": "array", "items": { "type": "string" } }
          }
        }
      }
    }
  }'::jsonb),
('fisioterapeuta', NULL, 'workout_plan', 'Ficha de Exercícios',
 '{
    "type": "object",
    "required": ["exercicios"],
    "properties": {
      "exercicios": {
        "type": "array",
        "items": {
          "type": "object",
          "required": ["nome", "series", "repeticoes"],
          "properties": {
            "nome":       { "type": "string" },
            "series":     { "type": "integer", "minimum": 1 },
            "repeticoes": { "type": "integer", "minimum": 1 },
            "observacao": { "type": "string" }
          }
        }
      }
    }
  }'::jsonb);
