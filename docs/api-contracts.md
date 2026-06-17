# Contratos de API — Agenda Negócios

Especificação dos microserviços, do API Gateway e do fluxo de autenticação/feature flags.

- **Estilo**: REST + JSON. Toda rota pública sob `/api/v1`.
- **Token**: JWT (access curto + refresh longo). Auth Service é o **único emissor** (Identity Provider).
- **Comunicação interna**: serviços confiam nos headers injetados pelo Gateway (rede privada). Serviço NUNCA acessa o banco de outro serviço.

---

## 0. O desafio cross-service: validar feature sem tocar no banco do Tenant

Regra de ouro dos microserviços: **um serviço não lê o banco de outro serviço.** Então como o Booking sabe se o tenant tem `chatbot_ai` ou `whatsapp`?

Três padrões possíveis:

| Padrão | Como funciona | Prós | Contras |
|--------|---------------|------|---------|
| **Chamada síncrona** | Booking chama `GET /tenants/{id}/features` do Auth a cada request | Sempre atualizado | Latência + acoplamento em runtime (Auth cai → Booking cai). Chatty. |
| **Claims no JWT** ✅ | Auth embute `plan` + `features` no token no login; serviços leem do token | Zero latência, zero acoplamento | Staleness: mudança de plano só reflete no próximo refresh |
| **Cache local via eventos** | Auth publica `tenant.updated`; cada serviço mantém réplica local | Rápido + desacoplado | Mais infra (broker), consistência eventual |

### Decisão para o projeto: **claims no JWT + injeção de headers pelo Gateway**

Funciona assim:
1. No login, o **Auth Service** (que é dono dos dados de tenant/plano) resolve as features efetivas (`plano + override de settings`, via `tenant_has_feature`) e **carimba dentro do JWT**.
2. O **Gateway** valida o JWT e **re-projeta** os claims em headers confiáveis (`X-Tenant-Features`, etc.).
3. Booking/Patient só **leem o header**. Nunca consultam o Tenant. Zero acoplamento em runtime.

**Trade-off (staleness) e como tratamos:**
- Access token é **curto (15 min)**. Se o cliente faz upgrade de plano, no próximo refresh (≤15 min) o token novo já vem com as features novas. Para o MVP isso é suficiente.
- Se um dia precisar de efeito **instantâneo**, o Auth publica um evento `tenant.plan_changed` e os serviços invalidam cache. Não precisa disso agora.

**Distinção crítica — entitlement booleano vs. cota numérica:**
- **"Pode usar WhatsApp?" (boolean)** → vai no JWT/header. Muda raramente.
- **"Quantas mensagens de IA já usou esse mês?" (contador)** → NÃO vai no JWT. É um contador que muda a cada mensagem. Quem consome o recurso (Chatbot Service) checa/incrementa um contador no **Redis** (`usage:{tenant_id}:ai_messages:{YYYY-MM}`) e compara com `limits.ai_messages_month`. Booking não se preocupa com isso.

---

## 1. API Gateway — roteamento e injeção de headers

### Roteamento (path-based)

| Prefixo público | Serviço destino |
|-----------------|-----------------|
| `/api/v1/auth/*` | Auth Service |
| `/api/v1/booking/*` | Booking Service |
| `/api/v1/patients/*` | Patient Service |
| `/api/v1/chatbot/*` | Chatbot-AI Service |

### Fluxo de cada request protegido

```
Cliente ──Authorization: Bearer <JWT>──▶ API Gateway
   1. Verifica assinatura + expiração do JWT
   2. STRIP: remove qualquer X-Tenant-* / X-User-* que o cliente tenha mandado  (anti-spoofing)
   3. Decodifica claims e INJETA headers confiáveis
   4. Encaminha para o serviço na rede privada
                              │
                              ▼
                     Booking / Patient / ...
              (confiam nos headers; não validam JWT de novo)
```

> **Segurança**: o passo 2 é obrigatório. Sem ele, um cliente poderia mandar `X-Tenant-Id` de outra empresa e furar o isolamento. Os serviços só confiam nesses headers porque **apenas o Gateway** os alcança (rede privada / mTLS). Defesa em profundidade opcional: Gateway assina os headers (HMAC) e os serviços verificam.

### Headers injetados pelo Gateway

| Header | Exemplo | Uso |
|--------|---------|-----|
| `X-Tenant-Id` | `a1b2...` (UUID) | Isolamento multi-tenant (vira `SET app.current_tenant` no RLS) |
| `X-Tenant-Plan` | `premium` | Informativo |
| `X-Tenant-Features` | `online_booking,whatsapp,chatbot_ai` | **Validação de feature** |
| `X-User-Id` | `c3d4...` (UUID) | Quem está agindo |
| `X-User-Role` | `professional` | Autorização (owner/admin/professional/staff/client) |
| `X-Actor` | `staff` ou `client` | Distingue equipe de cliente final |
| `X-Niche` | `nutricionista` | Patient usa para carregar templates certos |
| `X-Request-Id` | `req_...` | Tracing distribuído entre serviços |

### Rotas públicas (sem JWT)
`POST /auth/register`, `POST /auth/login`, `POST /auth/portal/login`, `POST /auth/refresh`, e os webhooks (`/chatbot/webhook/*`).

---

## 2. Formato do JWT (emitido pelo Auth)

```json
{
  "sub": "c3d4e5f6-...",            // id do user ou client
  "actor": "staff",                  // "staff" | "client"
  "tenant_id": "a1b2c3d4-...",
  "role": "professional",            // owner|admin|professional|staff|client
  "niche": "nutricionista",
  "plan": "premium",
  "features": ["online_booking", "whatsapp", "chatbot_ai"],
  "type": "access",                  // "access" | "refresh"
  "iat": 1750000000,
  "exp": 1750000900                  // access = 15 min
}
```

---

## 3. Auth Service

> Único emissor de token (staff **e** clientes). Dono de `niches`, `plans`, `tenants`, `users`, e das credenciais de portal do cliente.

### `POST /api/v1/auth/register` — cria empresa + dono (signup)
```json
// Request
{
  "company_name": "Clínica NutriVida",
  "niche_slug": "nutricionista",
  "plan_code": "pro",
  "owner": {
    "name": "Dra. Ana Souza",
    "email": "ana@nutrivida.com",
    "password": "********"
  }
}
// 201 Response
{
  "tenant": { "id": "a1b2...", "slug": "nutrivida", "plan_code": "pro" },
  "user": { "id": "c3d4...", "role": "owner", "email": "ana@nutrivida.com" },
  "tokens": { "access_token": "ey...", "refresh_token": "ey...", "expires_in": 900 }
}
```

### `POST /api/v1/auth/login` — login da equipe
```json
// Request
{ "tenant_slug": "nutrivida", "email": "ana@nutrivida.com", "password": "********" }
// 200 Response
{
  "user": { "id": "c3d4...", "name": "Dra. Ana", "role": "owner" },
  "tokens": { "access_token": "ey...", "refresh_token": "ey...", "expires_in": 900 }
}
```

### `POST /api/v1/auth/portal/login` — login do cliente final (portal)
```json
// Request
{ "tenant_slug": "nutrivida", "email": "joao@email.com", "password": "********" }
// 200 Response  → token com actor:"client", role:"client"
{ "client": { "id": "f7g8...", "name": "João" }, "tokens": { ... } }
```

### `POST /api/v1/auth/refresh`
```json
{ "refresh_token": "ey..." }   // → novo par de tokens (features atualizadas aqui)
```

### `GET /api/v1/auth/me` — contexto do usuário logado (frontend usa p/ montar UI)
```json
// 200 Response
{
  "user": { "id": "c3d4...", "name": "Dra. Ana", "role": "owner" },
  "tenant": { "id": "a1b2...", "name": "Clínica NutriVida", "niche": "nutricionista", "plan": "pro" },
  "features": ["online_booking", "whatsapp"],
  "branding": { "logo_url": "...", "primary_color": "#16a34a" }
}
```

### `GET /internal/tenants/{id}/features` — uso interno (Gateway/serviços), não exposto

---

## 4. Booking Service

> Dono de `services`, `appointments`, `schedule_blocks`. Lê `X-Tenant-Id`, `X-User-*`, `X-Tenant-Features`.

### `GET /api/v1/booking/appointments` — lista agendamentos
Query: `?from=2026-06-16&to=2026-06-20&professional_id=...&status=scheduled`
```json
// 200 Response
{
  "data": [
    {
      "id": "ap1...", "client": { "id": "f7g8...", "name": "João" },
      "professional_id": "c3d4...", "service_id": "sv1...",
      "starts_at": "2026-06-17T14:00:00Z", "ends_at": "2026-06-17T15:00:00Z",
      "status": "scheduled", "source": "panel"
    }
  ],
  "pagination": { "page": 1, "per_page": 50, "total": 12 }
}
```

### `POST /api/v1/booking/appointments` — cria agendamento
```json
// Request
{
  "client_id": "f7g8...",
  "professional_id": "c3d4...",
  "service_id": "sv1...",
  "starts_at": "2026-06-17T14:00:00Z",
  "source": "portal",            // panel | portal | chatbot | whatsapp
  "notes": "Primeira consulta"
}
// 201 Response → o agendamento criado
```
> **Gating de feature aqui**: se `source` ∈ {`portal`,`chatbot`,`whatsapp`}, o serviço exige `online_booking` em `X-Tenant-Features`; senão retorna `403 FEATURE_NOT_AVAILABLE`. Ver §6.

### `PATCH /api/v1/booking/appointments/{id}` — remarcar / mudar status
```json
{ "starts_at": "2026-06-18T10:00:00Z", "status": "confirmed" }
```

### `GET /api/v1/booking/availability` — horários livres
Query: `?professional_id=...&service_id=...&date=2026-06-17`
```json
{ "slots": ["09:00", "10:00", "11:00", "15:00"] }
```

### `POST /api/v1/booking/blocks` — bloquear horário
```json
{ "professional_id": "c3d4...", "starts_at": "...", "ends_at": "...", "reason": "Almoço" }
```

### `GET/POST /api/v1/booking/services` — gerenciar serviços ofertados
```json
// POST Request
{ "name": "Consulta de Retorno", "duration_minutes": 30, "price_cents": 12000, "color": "#16a34a" }
```

---

## 5. Patient Service

> Dono de `clients`, `record_templates`, `prescricoes_evolucoes`. Usa `X-Niche` p/ resolver templates.

### `GET /api/v1/patients/clients` — lista clientes
Query: `?search=joão&page=1`

### `POST /api/v1/patients/clients` — cadastra cliente
```json
{
  "name": "João Pereira", "email": "joao@email.com", "phone": "+5511999998888",
  "birth_date": "1990-05-10",
  "profile": { "objetivo": "Emagrecimento", "altura_cm": 178 }   // JSONB flexível
}
```

### `GET /api/v1/patients/templates` — templates do nicho (dirige o formulário dinâmico)
> Resolvido pelo `X-Niche`. O frontend usa `ui_schema` para renderizar o form sozinho.
```json
{
  "data": [
    { "code": "diet_plan", "name": "Plano Alimentar", "json_schema": {...}, "ui_schema": {...} }
  ]
}
```

### `GET /api/v1/patients/clients/{id}/records` — histórico de prescrições/evoluções
```json
{
  "data": [
    { "id": "rec1...", "record_type": "diet_plan", "title": "Plano - Junho",
      "valid_from": "2026-06-01", "valid_until": "2026-06-30", "status": "active" }
  ]
}
```

### `POST /api/v1/patients/clients/{id}/records` — cria prescrição (o coração híbrido)
```json
// NUTRICIONISTA — mesma rota, JSON específico do nicho em "dados"
{
  "template_code": "diet_plan",
  "record_type": "diet_plan",
  "title": "Plano Alimentar - Junho",
  "appointment_id": "ap1...",
  "valid_from": "2026-06-01", "valid_until": "2026-06-30",
  "visible_to_client": true,
  "dados": {
    "calorias_diarias": 1800,
    "refeicoes": [
      { "horario": "08:00", "nome": "Café", "itens": ["2 ovos", "1 fruta"] }
    ]
  }
}
```
```json
// FISIOTERAPEUTA — MESMA rota, "dados" com outro formato
{
  "template_code": "workout_plan",
  "record_type": "workout_plan",
  "title": "Ficha de Exercícios - Semana 1",
  "dados": {
    "exercicios": [
      { "nome": "Agachamento", "series": 3, "repeticoes": 12, "observacao": "sem carga" }
    ]
  }
}
```
> O Patient valida `dados` contra o `json_schema` do template antes de salvar.

### `GET /api/v1/patients/records/{id}` · `PATCH /api/v1/patients/records/{id}`

---

## 6. Exemplo: validação de feature dentro do Booking

```javascript
// middleware no Booking Service — sem tocar no banco do Tenant
function requireFeature(feature) {
  return (req, res, next) => {
    const features = (req.headers['x-tenant-features'] || '').split(',');
    if (!features.includes(feature)) {
      return res.status(403).json({
        error: {
          code: 'FEATURE_NOT_AVAILABLE',
          message: `O plano atual não inclui o recurso "${feature}".`,
          details: { feature, upgrade_url: '/billing/plans' }
        }
      });
    }
    next();
  };
}

// uso: agendamento self-service exige online_booking
router.post('/appointments', (req, res, next) => {
  const selfService = ['portal', 'chatbot', 'whatsapp'].includes(req.body.source);
  return selfService ? requireFeature('online_booking')(req, res, next) : next();
}, createAppointment);
```

---

## 7. Envelope de erro padrão (todos os serviços)

```json
{ "error": { "code": "VALIDATION_ERROR", "message": "...", "details": { } } }
```
Códigos comuns: `UNAUTHORIZED` (401), `FORBIDDEN` (403), `FEATURE_NOT_AVAILABLE` (403),
`NOT_FOUND` (404), `VALIDATION_ERROR` (422), `QUOTA_EXCEEDED` (429).
