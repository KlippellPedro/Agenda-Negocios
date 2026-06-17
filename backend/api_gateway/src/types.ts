export interface JwtPayload {
  sub: string; // user_id
  actor?: 'staff' | 'client';
  tenant_id: string;
  role: string;
  niche?: string;
  plan?: string;
  features?: string[];
  type?: string;
  iat?: number;
  exp?: number;
}

// Disponibiliza req.auth tipado em toda a aplicação Express.
declare global {
  // eslint-disable-next-line @typescript-eslint/no-namespace
  namespace Express {
    interface Request {
      auth?: JwtPayload;
    }
  }
}
