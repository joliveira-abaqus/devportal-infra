#!/usr/bin/env bash
# Script idempotente para popular o banco de dados com schema e dados de teste
# Executa via docker exec — não requer psql instalado no host

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
ENV_FILE="${ENV_FILE:-$PROJECT_DIR/.env}"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }

# Carrega variáveis do .env sem sobrescrever variáveis já definidas no ambiente
load_env() {
    local file="$1"
    [ -f "$file" ] || return 0

    while IFS='=' read -r key value; do
        [[ -z "$key" || "$key" =~ ^[[:space:]]*# ]] && continue
        key="${key//[[:space:]]/}"
        value="${value%$'\r'}"
        value="${value#\"}"
        value="${value%\"}"
        value="${value#\'}"
        value="${value%\'}"
        if [ -z "${!key+x}" ]; then
            export "$key=$value"
        fi
    done < "$file"
}

load_env "$ENV_FILE"

SEED_PROFILE="${SEED_PROFILE:-dev}"

if [ "$SEED_PROFILE" = "test" ]; then
    CONTAINER="${POSTGRES_CONTAINER:-devportal-postgres-test}"
    PGUSER="${PGUSER:-${POSTGRES_TEST_USER:-devportal_test}}"
    PGDATABASE="${PGDATABASE:-${POSTGRES_TEST_DB:-devportal_test}}"
else
    CONTAINER="${POSTGRES_CONTAINER:-devportal-postgres}"
    PGUSER="${PGUSER:-${POSTGRES_USER:-devportal}}"
    PGDATABASE="${PGDATABASE:-${POSTGRES_DB:-devportal}}"
fi

# Verifica se o container está em execução
if ! docker inspect --format='{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q "^true$"; then
    error "Container '${CONTAINER}' não está em execução. Suba os serviços antes de rodar o seed."
fi

# Aguarda PostgreSQL aceitar conexões
MAX_RETRIES="${SEED_MAX_RETRIES:-15}"
RETRY_INTERVAL="${SEED_RETRY_INTERVAL:-2}"
retries=0

while ! docker exec "$CONTAINER" pg_isready -U "$PGUSER" -d "$PGDATABASE" &>/dev/null; do
    retries=$((retries + 1))
    if [ "$retries" -ge "$MAX_RETRIES" ]; then
        error "PostgreSQL no container '${CONTAINER}' não ficou pronto após $((MAX_RETRIES * RETRY_INTERVAL))s."
    fi
    warn "Aguardando PostgreSQL no container '${CONTAINER}'... (${retries}/${MAX_RETRIES})"
    sleep "$RETRY_INTERVAL"
done

info "Conectando ao PostgreSQL no container ${CONTAINER} (db: ${PGDATABASE}, user: ${PGUSER})..."

docker exec -i "$CONTAINER" psql -v ON_ERROR_STOP=1 -U "$PGUSER" -d "$PGDATABASE" <<'SQL'
BEGIN;

-- Tabela de usuários
CREATE TABLE IF NOT EXISTS users (
    id            BIGSERIAL    PRIMARY KEY,
    email         VARCHAR(255) NOT NULL UNIQUE,
    name          VARCHAR(255) NOT NULL,
    password_hash VARCHAR(255) NOT NULL,
    created_at    TIMESTAMP    NOT NULL DEFAULT NOW(),
    updated_at    TIMESTAMP    NOT NULL DEFAULT NOW()
);

-- Tabela de requisições
CREATE TABLE IF NOT EXISTS requests (
    id          BIGSERIAL    PRIMARY KEY,
    user_id     BIGINT       NOT NULL REFERENCES users(id),
    title       VARCHAR(255) NOT NULL,
    description TEXT,
    status      VARCHAR(50)  NOT NULL DEFAULT 'PENDING',
    created_at  TIMESTAMP    NOT NULL DEFAULT NOW(),
    updated_at  TIMESTAMP    NOT NULL DEFAULT NOW()
);

-- Tabela de eventos de requisição
CREATE TABLE IF NOT EXISTS request_events (
    id          BIGSERIAL    PRIMARY KEY,
    request_id  BIGINT       NOT NULL REFERENCES requests(id),
    event_type  VARCHAR(100) NOT NULL,
    payload     JSONB,
    created_at  TIMESTAMP    NOT NULL DEFAULT NOW()
);

-- Índices
CREATE INDEX IF NOT EXISTS idx_requests_user_id ON requests(user_id);
CREATE INDEX IF NOT EXISTS idx_requests_status ON requests(status);
CREATE INDEX IF NOT EXISTS idx_request_events_request_id ON request_events(request_id);

-- Usuário de teste (idempotente)
-- Senha: DevPortal123! (bcrypt hash)
INSERT INTO users (email, name, password_hash)
VALUES (
    'dev@devportal.local',
    'Dev User',
    '$2b$10$rjN9E7P0rombOVtOhFryuOVciZSvb.OI8SLfmFdqlFpyHeRCig3cq'
)
ON CONFLICT (email) DO NOTHING;

COMMIT;
SQL

info "Banco de dados populado com sucesso (operação idempotente)!"
