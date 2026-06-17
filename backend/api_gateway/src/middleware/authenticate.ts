import type { Request, Response, NextFunction } from 'express';
import jwt from 'jsonwebtoken';

import { config, isPublicPath } from '../config';
import type { JwtPayload } from '../types';

export function authenticate(req: Request, res: Response, next: NextFunction): void {
  // Rotas públicas (login, register, health) passam sem token.
  if (isPublicPath(req.path)) {
    next();
    return;
  }

  const header = req.headers.authorization;
  if (!header || !header.startsWith('Bearer ')) {
    res.status(401).json({ error: { code: 'UNAUTHORIZED', message: 'Token de acesso ausente' } });
    return;
  }

  const token = header.slice('Bearer '.length).trim();

  try {
    const payload = jwt.verify(token, config.jwtSecret, {
      algorithms: [config.jwtAlgorithm],
    }) as unknown as JwtPayload;

    req.auth = payload;

    // --- Injeção dos headers confiáveis (consumidos por booking/patient) ---
    req.headers['x-tenant-id'] = payload.tenant_id;
    req.headers['x-user-id'] = payload.sub;
    req.headers['x-user-role'] = payload.role;
    req.headers['x-tenant-features'] = (payload.features ?? []).join(',');
    // Extras úteis do nosso contrato (não pedidos, mas baratos e usados depois):
    if (payload.actor) req.headers['x-actor'] = payload.actor;
    if (payload.niche) req.headers['x-niche'] = payload.niche;

    next();
  } catch {
    res.status(401).json({ error: { code: 'INVALID_TOKEN', message: 'Token inválido ou expirado' } });
  }
}
