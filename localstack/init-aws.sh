#!/usr/bin/env bash
# Script de inicialização do LocalStack (idempotente)
# Executado automaticamente quando o LocalStack fica ready

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }

S3_BUCKET="${S3_BUCKET:-devportal-attachments}"
SQS_QUEUE_NAME="${SQS_QUEUE_NAME:-devportal-requests}"

if awslocal s3api head-bucket --bucket "$S3_BUCKET" 2>/dev/null; then
    warn "Bucket S3 '${S3_BUCKET}' já existe — pulando criação."
else
    info "Criando bucket S3: ${S3_BUCKET}"
    awslocal s3 mb "s3://${S3_BUCKET}"
fi

if awslocal sqs get-queue-url --queue-name "$SQS_QUEUE_NAME" &>/dev/null; then
    warn "Fila SQS '${SQS_QUEUE_NAME}' já existe — pulando criação."
else
    info "Criando fila SQS: ${SQS_QUEUE_NAME}"
    awslocal sqs create-queue --queue-name "$SQS_QUEUE_NAME" >/dev/null
fi

info "Recursos AWS locais verificados com sucesso!"
awslocal s3 ls
awslocal sqs list-queues
