# DevPortal — Infraestrutura Local

Infraestrutura de desenvolvimento e testes locais para o **DevPortal**. Este repositório contém a configuração Docker Compose (com profiles `dev` e `test`, credenciais parametrizadas via `.env` e `depends_on` com `condition: service_healthy`) e scripts idempotentes para subir e popular os serviços necessários.

## Pré-requisitos

- [Docker](https://docs.docker.com/get-docker/) (>= 20.10)
- [Docker Compose](https://docs.docker.com/compose/install/) (plugin v2)

## Como rodar

### Setup automático (recomendado — idempotente)

```bash
# Ambiente de desenvolvimento (profile padrão: dev)
./scripts/setup-dev.sh

# Ambiente de testes isolado (profile: test)
./scripts/setup-dev.sh test
```

O script `setup-dev.sh` pode ser executado múltiplas vezes com segurança (é idempotente):
1. Verifica se Docker, Docker Compose e o daemon Docker estão disponíveis
2. Cria `.env` a partir de `.env.example` apenas se ainda não existir (nunca sobrescreve `.env` existente)
3. Sobe os serviços do profile escolhido (`dev` ou `test`)
4. Aguarda todos os serviços ficarem `healthy`
5. Executa o seed idempotente do banco de dados (`./scripts/seed-db.sh`)

### Setup manual com profiles

```bash
# Copiar variáveis de ambiente (ajuste conforme necessário; nunca commite o .env)
cp .env.example .env

# Subir ambiente de desenvolvimento (PostgreSQL, Redis, LocalStack + dev-init)
docker compose --profile dev up -d

# Subir ambiente de testes (PostgreSQL efêmero em tmpfs, Redis de teste, LocalStack + test-init)
docker compose --profile test up -d

# Verificar status dos serviços
docker compose --profile dev --profile test ps

# Popular o banco de dados (idempotente)
./scripts/seed-db.sh                  # profile dev
SEED_PROFILE=test ./scripts/seed-db.sh # profile test
```

> **Nota:** Executar `docker compose up -d` sem `--profile` sobe os serviços base (`postgres`, `redis` e `localstack`) com os valores padrão definidos no `docker-compose.yml` / `.env`. Os serviços `dev-init` (profile `dev`) e `test-init` (profile `test`) utilizam `depends_on` com `condition: service_healthy` para garantir a prontidão dos serviços dependentes.

## Serviços, Profiles e Portas

| Serviço         | Profile   | Porta padrão | Descrição                                                     |
|-----------------|-----------|--------------|---------------------------------------------------------------|
| `postgres`      | padrão    | `5432`       | Banco PostgreSQL de desenvolvimento (volume `pgdata`)         |
| `redis`         | padrão    | `6379`       | Cache e filas de desenvolvimento                              |
| `localstack`    | padrão    | `4566`       | Emulação de serviços AWS (`s3`, `sqs`)                        |
| `dev-init`      | `dev`     | —            | Verificação de prontidão (`depends_on: service_healthy`)      |
| `postgres-test` | `test`    | `5433`       | Banco PostgreSQL isolado para testes (`tmpfs` efêmero)        |
| `redis-test`    | `test`    | `6380`       | Redis isolado para testes                                     |
| `test-init`     | `test`    | —            | Verificação de prontidão dos serviços de teste (`healthy`)    |

### Credenciais padrão (parametrizáveis via `.env`)

| Ambiente | Serviço         | Usuário          | Senha            | Database         | Porta  |
|----------|-----------------|------------------|------------------|------------------|--------|
| `dev`    | `postgres`      | `devportal`      | `devportal`      | `devportal`      | `5432` |
| `test`   | `postgres-test` | `devportal_test` | `devportal_test` | `devportal_test` | `5433` |

### Recursos AWS (LocalStack)

| Recurso   | Variável         | Padrão                                                  |
|-----------|------------------|---------------------------------------------------------|
| S3 Bucket | `S3_BUCKET`      | `devportal-attachments`                                 |
| SQS Queue | `SQS_QUEUE_NAME` | `devportal-requests` (`http://localhost:4566/000000000000/devportal-requests`) |

O script `localstack/init-aws.sh` é idempotente: verifica se o bucket S3 e a fila SQS já existem antes de criá-los.

### Usuário de teste (seed)

| Campo | Valor                  |
|-------|------------------------|
| Email | `dev@devportal.local`  |
| Senha | `DevPortal123!`        |

## Variáveis de Ambiente

Todas as credenciais, portas e recursos do `docker-compose.yml` são parametrizados via `.env` (com valores padrão seguros para desenvolvimento local). O arquivo `.env.example` lista todas as variáveis suportadas:

```bash
cp .env.example .env
```

> Nunca commite o arquivo `.env` real ou segredos — `.env` já está listado no `.gitignore`.

## Como resetar o ambiente

```bash
# Parar serviços de todos os profiles e remover volumes (apaga dados persistidos)
docker compose --profile dev --profile test down -v

# Subir novamente do zero
./scripts/setup-dev.sh
```

## Validação local

Antes de abrir PR, valide a configuração do Compose e os shell scripts:

```bash
docker compose config --quiet
docker compose --profile dev config --quiet
docker compose --profile test config --quiet
shellcheck localstack/init-aws.sh scripts/seed-db.sh scripts/setup-dev.sh
```

## Estrutura do Projeto

```
devportal-infra/
├── docker-compose.yml            # Definição dos serviços, healthchecks, depends_on e profiles dev/test
├── docker-compose.override.yml   # Overrides de debug/logging para desenvolvimento local
├── localstack/
│   └── init-aws.sh               # Inicialização idempotente de recursos AWS locais (S3/SQS)
├── scripts/
│   ├── seed-db.sh                # Seed idempotente do banco de dados (profiles dev/test)
│   └── setup-dev.sh              # Setup completo e idempotente do ambiente local
├── .github/
│   └── workflows/
│       └── ci.yml                # Pipeline de CI
├── .env.example                  # Template sincronizado de variáveis de ambiente
├── .gitignore                    # Arquivos ignorados pelo Git
└── README.md                     # Esta documentação
```

## CI/CD

O pipeline de CI (GitHub Actions) valida automaticamente em push/PR para `main`:
- Sintaxe do `docker-compose.yml` (padrão e profiles `dev` e `test`)
- Lint dos shell scripts com `shellcheck`
- Smoke test: sobe os serviços com profile `dev`, verifica health/conectividade e executa o seed duas vezes para validar idempotência
