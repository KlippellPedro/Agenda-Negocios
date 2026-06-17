import type { Request, Response, NextFunction } from 'express';

// Headers de confiança que SÓ o Gateway pode setar. Removemos qualquer um que
// venha do cliente (anti-spoofing): senão alguém mandaria X-Tenant-ID de outra
// empresa e furaria o isolamento multi-tenant.
const SPOOFABLE_HEADERS = [
  'x-tenant-id',
  'x-user-id',
  'x-user-role',
  'x-tenant-features',
  'x-actor',
  'x-niche',
];

export function stripClientHeaders(req: Request, _res: Response, next: NextFunction): void {
  for (const name of SPOOFABLE_HEADERS) {
    delete req.headers[name];
  }
  next();
}
