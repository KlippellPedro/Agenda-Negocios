# ============================================================================
#  API Gateway (Node.js/TS) — multi-stage: dev (hot reload) | build | prod
#  Dev:  build com  target: dev   (o compose usa isso)
#  Prod: build sem target (usa o último estágio) → roda o JS compilado
# ============================================================================

# ---- base: dependências de sistema + manifestos ----
FROM node:20-alpine AS base
WORKDIR /app
COPY package*.json ./

# ---- dev: instala tudo (inc. devDeps) e roda com hot reload ----
FROM base AS dev
RUN npm install
COPY . .
EXPOSE 8080
CMD ["npm", "run", "dev"]

# ---- build: compila TypeScript -> dist/ ----
FROM base AS build
RUN npm install
COPY . .
RUN npm run build

# ---- prod: imagem enxuta só com deps de produção + JS compilado ----
FROM node:20-alpine AS prod
WORKDIR /app
ENV NODE_ENV=production
COPY package*.json ./
RUN npm install --omit=dev
COPY --from=build /app/dist ./dist
EXPOSE 8080
CMD ["node", "dist/index.js"]

# Nota: quando existir package-lock.json, troque `npm install` por `npm ci`
# nos estágios build/prod para builds 100% reproduzíveis.
