import dotenv from 'dotenv';

dotenv.config();

export const config = {
  port: Number(process.env.PORT ?? 8080),
  jwtSecret: process.env.JWT_SECRET ?? 'dev-secret-change-me',
  jwtAlgorithm: 'HS256' as const,
  redisUrl: process.env.REDIS_URL ?? 'redis://redis:6379/0',
  services: {
    auth: process.env.AUTH_SERVICE_URL ?? 'http://auth-service:8000',
    booking: process.env.BOOKING_SERVICE_URL ?? 'http://booking-service:8000',
    patient: process.env.PATIENT_SERVICE_URL ?? 'http://patient-service:8000',
  },
};

// Rotas públicas: NÃO exigem JWT (login/registro precisam ser acessíveis sem token).
const PUBLIC_PATHS = [
  '/health',
  '/auth/login',
  '/auth/register',
  '/auth/portal/login',
  '/auth/refresh',
];

export function isPublicPath(path: string): boolean {
  return PUBLIC_PATHS.some((p) => path === p || path.startsWith(`${p}/`));
}
