-- ============================================================================
--  AUTH SERVICE  —  banco: auth_db  (PostgreSQL 14+)
--
--  Identity Provider ÚNICO da plataforma. Emite TODOS os JWTs (equipe E clientes).
--  Dono de: niches, plans, tenants, users (equipe) e client_credentials (login do cliente).
--
--  Sobre RLS: este serviço NÃO usa Row Level Security. A maioria das operações
--  (ex.: login por slug) acontece ANTES de existir um contexto de tenant — uma
--  policy bloquearia o próprio login. O isolamento aqui é garantido por filtro
--  EXPLÍCITO (WHERE tenant_id = ?) e por constraints UNIQUE escopadas por tenant.
--  A RLS vive nos serviços de negócio (Booking/Patient), que sempre recebem o
--  X-Tenant-Id já resolvido pelo Gateway.
-- ============================================================================
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

CREATE OR REPLACE FUNCTION set_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = now();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- ----------------------------------------------------------------------------
-- NICHES (catálogo global de profissões/segmentos)
--   Catálogo canônico. Outros serviços referenciam pelo SLUG (string estável),
--   não pelo UUID — o Gateway já injeta o slug em X-Niche.
-- ----------------------------------------------------------------------------
CREATE TABLE niches (
    id          UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    slug        TEXT        NOT NULL UNIQUE,          -- 'nutricionista', 'fisioterapeuta'
    name        TEXT        NOT NULL,
    description TEXT,
    is_active   BOOLEAN     NOT NULL DEFAULT TRUE,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ----------------------------------------------------------------------------
-- PLANS (catálogo de planos — define o que cada plano LIBERA por padrão)
-- ----------------------------------------------------------------------------
CREATE TABLE plans (
    code        TEXT        PRIMARY KEY,              -- 'basic', 'pro', 'premium'
    name        TEXT        NOT NULL,
    price_cents INT         NOT NULL DEFAULT 0 CHECK (price_cents >= 0),
    features    JSONB       NOT NULL DEFAULT '{}'::jsonb,  -- {"whatsapp": true, ...}
    limits      JSONB       NOT NULL DEFAULT '{}'::jsonb,  -- {"max_clients": 500, ...}
    is_active   BOOLEAN     NOT NULL DEFAULT TRUE,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ----------------------------------------------------------------------------
-- TENANTS (as empresas/profissionais que contratam o sistema)
-- ----------------------------------------------------------------------------
CREATE TABLE tenants (
    id          UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    niche_id    UUID        NOT NULL REFERENCES niches(id),
    plan_code   TEXT        NOT NULL DEFAULT 'basic' REFERENCES plans(code),
    name        TEXT        NOT NULL,
    slug        TEXT        NOT NULL UNIQUE,          -- subdomínio / id white-label
    document    TEXT,
    status      TEXT        NOT NULL DEFAULT 'trial'
                CHECK (status IN ('trial','active','past_due','suspended','cancelled')),
    branding    JSONB       NOT NULL DEFAULT '{}'::jsonb,
    settings    JSONB       NOT NULL DEFAULT '{}'::jsonb,  -- override de features por tenant
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    deleted_at  TIMESTAMPTZ
);
CREATE INDEX idx_tenants_niche  ON tenants(niche_id);
CREATE INDEX idx_tenants_status ON tenants(status);
CREATE TRIGGER trg_tenants_updated BEFORE UPDATE ON tenants
    FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- ----------------------------------------------------------------------------
-- USERS (equipe interna do tenant: dono, profissional, recepção)
-- ----------------------------------------------------------------------------
CREATE TABLE users (
    id             UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id      UUID        NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
    name           TEXT        NOT NULL,
    email          TEXT        NOT NULL,
    password_hash  TEXT        NOT NULL,
    role           TEXT        NOT NULL DEFAULT 'professional'
                   CHECK (role IN ('owner','admin','professional','staff')),
    phone          TEXT,
    avatar_url     TEXT,
    professional_data JSONB    NOT NULL DEFAULT '{}'::jsonb,  -- CRN/CREFITO/CREF, etc.
    is_active      BOOLEAN     NOT NULL DEFAULT TRUE,
    last_login_at  TIMESTAMPTZ,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    deleted_at     TIMESTAMPTZ,
    CONSTRAINT uq_users_tenant_email UNIQUE (tenant_id, email)
);
CREATE INDEX idx_users_tenant ON users(tenant_id);
CREATE TRIGGER trg_users_updated BEFORE UPDATE ON users
    FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- ----------------------------------------------------------------------------
-- CLIENT_CREDENTIALS  (NOVO — login do cliente final no Portal)
--   IdP único: a CREDENCIAL do cliente mora aqui, no Auth.
--   A FICHA CLÍNICA do cliente mora no Patient Service (tabela clients).
--   client_id  = REFERÊNCIA LÓGICA -> patient_db.clients.id (sem FK cross-DB).
--   email aqui é o de LOGIN; o e-mail/telefone de CONTATO ficam na ficha (Patient).
--   Linha só existe se o cliente foi convidado/ativou o portal (a maioria não ativa).
-- ----------------------------------------------------------------------------
CREATE TABLE client_credentials (
    id             UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id      UUID        NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
    client_id      UUID        NOT NULL,            -- REF LÓGICA -> patient_db.clients.id
    email          TEXT        NOT NULL,            -- e-mail de LOGIN
    password_hash  TEXT        NOT NULL,
    is_active      BOOLEAN     NOT NULL DEFAULT TRUE,
    last_login_at  TIMESTAMPTZ,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT uq_client_cred_email  UNIQUE (tenant_id, email),
    CONSTRAINT uq_client_cred_client UNIQUE (client_id)   -- 1 login por cliente
);
CREATE INDEX idx_client_cred_tenant ON client_credentials(tenant_id);
CREATE TRIGGER trg_client_cred_updated BEFORE UPDATE ON client_credentials
    FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- ----------------------------------------------------------------------------
-- tenant_has_feature(): fonte da verdade das features (plano + override).
--   Vive AQUI porque só o Auth tem tenants + plans. O resultado é carimbado
--   no JWT no login; os outros serviços leem do header X-Tenant-Features.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION tenant_has_feature(p_tenant_id UUID, p_feature TEXT)
RETURNS BOOLEAN AS $$
DECLARE
    v_override JSONB;
    v_plan     JSONB;
BEGIN
    SELECT t.settings, p.features INTO v_override, v_plan
      FROM tenants t JOIN plans p ON p.code = t.plan_code
     WHERE t.id = p_tenant_id;

    IF v_override ? (p_feature || '_enabled') THEN
        RETURN (v_override ->> (p_feature || '_enabled'))::boolean;
    END IF;
    RETURN COALESCE((v_plan ->> p_feature)::boolean, FALSE);
END;
$$ LANGUAGE plpgsql STABLE;

-- ----------------------------------------------------------------------------
-- SEEDS (dados de referência)
-- ----------------------------------------------------------------------------
INSERT INTO plans (code, name, price_cents, features, limits) VALUES
('basic',   'Básico',  4900,
    '{"online_booking": true, "whatsapp": false, "chatbot_ai": false}'::jsonb,
    '{"max_clients": 100,  "max_professionals": 1,  "ai_messages_month": 0}'::jsonb),
('pro',     'Pro',     9900,
    '{"online_booking": true, "whatsapp": true,  "chatbot_ai": false}'::jsonb,
    '{"max_clients": 500,  "max_professionals": 3,  "ai_messages_month": 0}'::jsonb),
('premium', 'Premium', 19900,
    '{"online_booking": true, "whatsapp": true,  "chatbot_ai": true}'::jsonb,
    '{"max_clients": 5000, "max_professionals": 10, "ai_messages_month": 5000}'::jsonb);

INSERT INTO niches (slug, name) VALUES
    ('nutricionista', 'Nutrição'),
    ('fisioterapeuta', 'Fisioterapia');
