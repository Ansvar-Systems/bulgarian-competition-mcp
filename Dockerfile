# Multi-stage build — preserves better-sqlite3 native binding by copying
# node_modules from the builder stage (where postinstall actually ran) instead
# of re-running `npm ci --ignore-scripts` in the production stage.
# See sector-mcp-binding-recovery handover (2026-05-10).

FROM node:20-slim AS builder
WORKDIR /app
COPY package.json package-lock.json* ./
# Build dependencies for better-sqlite3 native binding
RUN apt-get update && apt-get install -y --no-install-recommends \
    python3 make g++ \
  && rm -rf /var/lib/apt/lists/*
# Install ALL deps including devDependencies; postinstall is allowed to run so
# the better-sqlite3 prebuilt .node binding gets fetched/built.
RUN npm ci
COPY tsconfig.json ./
COPY src/ src/
RUN npm run build

FROM node:20-slim AS production
WORKDIR /app
ENV NODE_ENV=production
ENV CPC_BG_DB_PATH=/app/data/cpc-bg.db

COPY package.json package-lock.json* ./
# Bring node_modules from the builder so the better-sqlite3 native binding
# is preserved. Then prune devDependencies in place. NEVER re-run `npm ci
# --ignore-scripts` here — that strips the postinstall and breaks the binding.
COPY --from=builder /app/node_modules ./node_modules
RUN npm prune --omit=dev && npm cache clean --force

COPY --from=builder /app/dist/ dist/

# Database: the GHCR workflow's "Provision database" step downloads
# database.db.gz from the GitHub Release and gunzips it to data/database.db.
# We then copy it to the runtime path the MCP expects.
COPY data/database.db data/cpc-bg.db

RUN addgroup --system --gid 1001 mcp \
  && adduser --system --uid 1001 --ingroup mcp mcp \
  && chown -R mcp:mcp /app
USER mcp

HEALTHCHECK --interval=10s --timeout=5s --start-period=30s --retries=3 \
  CMD node -e "require('http').get('http://localhost:3000/health',r=>{process.exit(r.statusCode===200?0:1)}).on('error',()=>process.exit(1))"

CMD ["node", "dist/src/http-server.js"]
