import type { ServerResponse } from 'http';
import { createProxyMiddleware, type Options } from 'http-proxy-middleware';

import { config } from './config';

// Cada proxy é montado na raiz e filtra seu próprio prefixo (pathFilter).
// NÃO usamos pathRewrite: o path é preservado por inteiro no encaminhamento.
//   /auth/login        -> auth-service/auth/login
//   /bookings/... /slots/... -> booking-service/bookings|slots/...
//   /patients/...      -> patient-service/patients/...
function makeOptions(target: string, pathFilter: (path: string) => boolean): Options {
  return {
    target,
    changeOrigin: true,
    xfwd: true, // encaminha X-Forwarded-* para o serviço
    pathFilter,
    logger: console,
    on: {
      error(_err, _req, res) {
        const response = res as ServerResponse;
        if (!response.headersSent) {
          response.writeHead(502, { 'Content-Type': 'application/json' });
        }
        response.end(
          JSON.stringify({ error: { code: 'BAD_GATEWAY', message: 'Serviço indisponível' } }),
        );
      },
    },
  };
}

export const authProxy = createProxyMiddleware(
  makeOptions(config.services.auth, (path) => path.startsWith('/auth')),
);

export const bookingProxy = createProxyMiddleware(
  makeOptions(
    config.services.booking,
    (path) => path.startsWith('/bookings') || path.startsWith('/slots'),
  ),
);

export const patientProxy = createProxyMiddleware(
  makeOptions(config.services.patient, (path) => path.startsWith('/patients')),
);
