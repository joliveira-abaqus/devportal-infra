#!/usr/bin/env bash
# Script idempotente de setup do ambiente local (profiles: dev | test)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
ENV_FILE="${ENV_FILE:-$PROJECT_DIR/.env}"
ENV_EXAMPLE="$PROJECT_DIR/.env.example"

# Cores para output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # Sem cor

info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }

PROFILE="${1:-${COMPOSE_PROFILE:-dev}}"
case "$PROFILE" in
    dev|test) ;;
    *)
        error "Profile inválido: '${PROFILE}'. Use 'dev' ou 'test'."
        ;;
esac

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

# 1. Verificar se Docker está instalado e em execução
info "Verificando pré-requisitos..."
if ! command -v docker &>/dev/null; then
    error "Docker não está instalado. Instale o Docker antes de continuar: https://docs.docker.com/get-docker/"
fi

if ! docker compose version &>/dev/null; then
    error "Docker Compose (plugin) não está disponível. Verifique sua instalação do Docker."
fi

if ! docker info &>/dev/null; then
    error "Daemon do Docker não está em execução. Inicie o Docker e tente novamente."
fi

info "Docker e Docker Compose encontrados."

# 2. Garantir arquivo .env de forma idempotente (nunca sobrescreve .env existente)
if [ -f "$ENV_FILE" ]; then
    info "Arquivo .env já existe — mantendo configurações atuais."
elif [ -f "$ENV_EXAMPLE" ]; then
    cp "$ENV_EXAMPLE" "$ENV_FILE"
    info "Arquivo .env criado a partir de .env.example."
else
    warn "Arquivo .env.example não encontrado — usando valores padrão do docker-compose.yml."
fi

load_env "$ENV_FILE"

# 3. Subir serviços do profile selecionado
info "Subindo serviços com docker compose (profile: ${PROFILE})..."
cd "$PROJECT_DIR"
docker compose --profile "$PROFILE" up -d

# 4. Esperar serviços ficarem healthy
info "Aguardando serviços ficarem healthy..."

MAX_RETRIES="${HEALTH_MAX_RETRIES:-30}"
RETRY_INTERVAL="${HEALTH_RETRY_INTERVAL:-2}"

wait_for_healthy() {
    local service="$1"
    local retries=0
    local status

    while [ "$retries" -lt "$MAX_RETRIES" ]; do
        status=$(docker inspect --format='{{.State.Health.Status}}' "devportal-${service}" 2>/dev/null || echo "not_found")

        if [ "$status" = "healthy" ]; then
            info "${service} está healthy!"
            return 0
        fi

        retries=$((retries + 1))
        warn "${service}: aguardando... (${retries}/${MAX_RETRIES}) - status: ${status}"
        sleep "$RETRY_INTERVAL"
    done

    error "${service} não ficou healthy após $((MAX_RETRIES * RETRY_INTERVAL))s"
}

if [ "$PROFILE" = "test" ]; then
    wait_for_healthy "postgres-test"
    wait_for_healthy "redis-test"
    wait_for_healthy "localstack"
else
    wait_for_healthy "postgres"
    wait_for_healthy "redis"
    wait_for_healthy "localstack"
fi

# 5. Rodar seed idempotente do banco de dados
info "Executando seed idempotente do banco de dados (profile: ${PROFILE})..."
SEED_PROFILE="$PROFILE" "$SCRIPT_DIR/seed-db.sh"

# 6. Mensagem de sucesso
POSTGRES_PORT="${POSTGRES_PORT:-5432}"
POSTGRES_USER="${POSTGRES_USER:-devportal}"
POSTGRES_DB="${POSTGRES_DB:-devportal}"
REDIS_PORT="${REDIS_PORT:-6379}"
LOCALSTACK_PORT="${LOCALSTACK_PORT:-4566}"
S3_BUCKET="${S3_BUCKET:-devportal-attachments}"
SQS_QUEUE_NAME="${SQS_QUEUE_NAME:-devportal-requests}"
POSTGRES_TEST_PORT="${POSTGRES_TEST_PORT:-5433}"
POSTGRES_TEST_USER="${POSTGRES_TEST_USER:-devportal_test}"
POSTGRES_TEST_DB="${POSTGRES_TEST_DB:-devportal_test}"
REDIS_TEST_PORT="${REDIS_TEST_PORT:-6380}"

echo ""
echo "============================================="
echo -e "${GREEN}  Ambiente (${PROFILE}) pronto!${NC}"
echo "============================================="
echo ""
echo "  Serviços disponíveis:"
echo "  ─────────────────────────────────────────"
if [ "$PROFILE" = "test" ]; then
    echo "  PostgreSQL (test) : localhost:${POSTGRES_TEST_PORT}  (user: ${POSTGRES_TEST_USER} / db: ${POSTGRES_TEST_DB})"
    echo "  Redis (test)      : localhost:${REDIS_TEST_PORT}"
else
    echo "  PostgreSQL        : localhost:${POSTGRES_PORT}  (user: ${POSTGRES_USER} / db: ${POSTGRES_DB})"
    echo "  Redis             : localhost:${REDIS_PORT}"
fi
echo "  LocalStack        : localhost:${LOCALSTACK_PORT}"
echo "  S3 Bucket         : ${S3_BUCKET}"
echo "  SQS Queue         : ${SQS_QUEUE_NAME}"
echo ""
echo "  Usuário de teste:"
echo "  Email: dev@devportal.local"
echo "  Senha: DevPortal123!"
echo ""
echo "  Comandos úteis:"
echo "  docker compose --profile ${PROFILE} logs -f   # Ver logs"
echo "  docker compose --profile ${PROFILE} down      # Parar serviços"
echo "  docker compose --profile ${PROFILE} down -v   # Parar e remover volumes"
echo "  SEED_PROFILE=${PROFILE} ./scripts/seed-db.sh  # Re-popular o banco (idempotente)"
echo "============================================="
