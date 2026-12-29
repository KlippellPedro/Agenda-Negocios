# Agenda Negócios

Plataforma SaaS multi-tenant de agendamento, em arquitetura de microsserviços
(gateway de API, autenticação, agendamentos e pacientes, com PostgreSQL e
Docker Compose).

## Estado do projeto

**Pausado desde junho de 2026 e arquivado.** Este repositório guarda o ponto
em que o desenvolvimento parou; não é um produto pronto para uso.

- **Autenticação e agendamentos:** implementação parcial.
- **Pacientes:** apenas o endpoint `/health` e TODOs — sem as rotas de negócio.
- **Chatbot:** presente apenas como código comentado, não funcional.
- **Frontend e testes:** não existem neste repositório.

## Estrutura

| Pasta | Conteúdo |
| --- | --- |
| `backend/api_gateway/` | Gateway de API (Node/TypeScript) |
| `backend/auth_service/` | Serviço de autenticação (Python/Flask) |
| `backend/booking_service/` | Serviço de agendamentos (Python/Flask) |
| `backend/patient_service/` | Serviço de pacientes (Python/Flask, só `/health`) |
| `database/` | Schemas SQL por serviço |
| `docs/` | Contratos de API |
