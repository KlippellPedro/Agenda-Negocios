# Banco de Dados — Agenda Negócios

Cada microserviço tem o **seu próprio banco PostgreSQL**. Nenhum serviço acessa o
banco de outro: o que cruza fronteira é **referência lógica** (guarda só o UUID/slug,
sem foreign key) e a integridade é garantida pela aplicação + eventos.

```
database/
├─ auth_service/schema.sql      → banco: auth_db
├─ booking_service/schema.sql   → banco: booking_db
└─ patient_service/schema.sql   → banco: patient_db
```

## Quem é dono do quê

| Banco | Tabelas | Responsabilidade |
|-------|---------|------------------|
| **auth_db** (Auth) | `niches`, `plans`, `tenants`, `users`, `client_credentials` | Identidade (IdP único), tenants, planos e **todas as credenciais** (equipe e clientes) |
| **booking_db** (Booking) | `services`, `appointments`, `schedule_blocks` | Agenda e horários |
| **patient_db** (Patient) | `clients`, `record_templates`, `prescricoes_evolucoes` | **Ficha clínica** do cliente (sem senha) e prescrições dinâmicas |

## Decisão de IdP (importante)

A antiga tabela `clients` foi **dividida em duas responsabilidades**:

- **Login** (email + `password_hash`) → `auth_db.client_credentials` (Auth é o emissor único de JWT).
- **Ficha clínica + contato** (`profile`, `dados`, telefone) → `patient_db.clients`.

O elo é o `client_id` (referência lógica). O `clients.id` é gerado pelo **Patient**
(a ficha nasce primeiro); quando o cliente ativa o portal, o Auth cria a credencial
apontando para esse id. A maioria dos clientes nunca ativa portal → nem tem credencial.

## Mapa de referências CROSS-SERVICE (sem FK)

| Origem | Coluna | Aponta para (lógico) |
|--------|--------|----------------------|
| auth_db.client_credentials | `client_id` | patient_db.clients.id |
| booking_db.* | `tenant_id` | auth_db.tenants.id |
| booking_db.appointments | `professional_id` | auth_db.users.id |
| booking_db.appointments | `client_id` | patient_db.clients.id |
| booking_db.schedule_blocks | `professional_id` | auth_db.users.id |
| patient_db.* | `tenant_id` | auth_db.tenants.id |
| patient_db.record_templates | `niche_slug` | auth_db.niches.slug |
| patient_db.prescricoes_evolucoes | `professional_id`, `created_by` | auth_db.users.id |
| patient_db.prescricoes_evolucoes | `appointment_id` | booking_db.appointments.id |

> `tenant_id` está em todas as tabelas de negócio, mas a tabela `tenants` só existe
> no **auth_db**. Em booking/patient ele é coluna lógica (sem FK) — a RLS continua
> funcionando, pois só compara o valor da coluna com a variável de sessão.

## RLS: por que só Booking e Patient têm

- **Booking/Patient**: a app roda `SET app.current_tenant = '<X-Tenant-Id>'` por
  request e a RLS bloqueia automaticamente dados de outro tenant. Defesa em profundidade.
- **Auth**: NÃO usa RLS. Operações como login (busca por slug/email) acontecem
  ANTES de existir contexto de tenant — uma policy quebraria o login. O isolamento
  aqui é por `WHERE tenant_id = ?` explícito + UNIQUE escopado por tenant.

## Como subir cada banco (dev)

```bash
psql -h localhost -U postgres -c "CREATE DATABASE auth_db;"
psql -h localhost -U postgres -c "CREATE DATABASE booking_db;"
psql -h localhost -U postgres -c "CREATE DATABASE patient_db;"

psql -h localhost -U postgres -d auth_db    -f auth_service/schema.sql
psql -h localhost -U postgres -d booking_db -f booking_service/schema.sql
psql -h localhost -U postgres -d patient_db -f patient_service/schema.sql
```

(No próximo passo isso vira serviço no `docker-compose`, com um banco por container
ou múltiplos bancos no mesmo Postgres.)
