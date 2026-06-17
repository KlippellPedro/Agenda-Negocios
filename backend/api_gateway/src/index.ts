import express from 'express';
import helmet from 'helmet';
import cors from 'cors';

import { config } from './config';
import { stripClientHeaders } from './middleware/stripClientHeaders';
import { authenticate } from './middleware/authenticate';
import { authProxy, bookingProxy, patientProxy } from './proxy';

const app = express();

app.use(helmet());
app.use(cors());

// IMPORTANTE: o Gateway NÃO faz body-parsing (sem express.json()).
// Parsear o corpo consumiria o stream e quebraria o proxy de POST (login/register).

// 1. Remove headers X-* forjados pelo cliente (anti-spoofing) — antes de tudo.
app.use(stripClientHeaders);

// Health do próprio Gateway (público).
app.get('/health', (_req, res) => {
  res.json({ status: 'ok', service: 'api-gateway' });
});

// 2. Valida o JWT (exceto rotas públicas) e injeta os headers confiáveis.
app.use(authenticate);

// 3. Proxy por prefixo de path (path preservado no encaminhamento).
app.use(authProxy);
app.use(bookingProxy);
app.use(patientProxy);

// Qualquer rota não roteada -> 404.
app.use((_req, res) => {
  res.status(404).json({ error: { code: 'NOT_FOUND', message: 'Rota não encontrada no Gateway' } });
});

app.listen(config.port, () => {
  console.log(`[api-gateway] ouvindo na porta ${config.port}`);
});
