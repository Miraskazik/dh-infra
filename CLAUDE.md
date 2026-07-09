# CLAUDE.md — dh-infra

## Role repa

Centrální infrastruktura systému **Dog Hotel**: `docker-compose.yml` celého systému
(Kafka KRaft, Keycloak, PostgreSQL per BC, kontejnery služeb), katalog Kafka eventů
(`docs/event-catalog.md`) a systémová dokumentace (`docs/architecture.md`).
Žádný aplikační kód.

Stack systému: Java 25 · Spring Boot 4.1.0 · Maven · PostgreSQL (database-per-service)
· Kafka (KRaft) · Keycloak.

## Související repa

- `bc-dh-auth` — Keycloak realm export (compose ho mountuje z `../bc-dh-auth`)
- `bc-dh-{customer,dog,reservation,billing}` + `*-api` — služby a kontrakty
- `bff-dog-hotel` — BFF

Sesterská repa se klonují vedle tohoto repa (compose používá relativní cesty `../`).

## Konvence

- **Contract-first:** změny API se dělají výhradně v `*-api` repech, nikdy ve službě.
- **Kafka topicy:** `dh.<domena>.<udalost>`; každý nový topic MUSÍ být zapsán
  v `docs/event-catalog.md` (producent, konzument, payload). Jediný producent
  eventů je `bc-dh-reservation`.
- **Porty:** BFF 8080 · customer 8081 · dog 8082 · reservation 8083 · billing 8084 ·
  Keycloak 8090 · Kafka 9092/19092 · PostgreSQL 5433–5436. Změna portu = změna
  v `docs/architecture.md` + README + compose.
- **Secrety:** nikdy necommitovat reálné secrety; dev defaulty v compose jsou
  jen pro lokální běh, reálné hodnoty přes `.env` (gitignorováno).

## Příkazy

- validace compose: `GITHUB_ACTOR=x GITHUB_TOKEN=x docker compose --profile services config --quiet`
- lint dokumentace: `npx markdownlint-cli2 "**/*.md"`
- spuštění infrastruktury: `docker compose up -d`
- celý systém: `docker compose --profile services up -d --build`

## Git workflow

- default branch `main`; práce ve feature branchích `feat/…`, `fix/…`, `chore/…` → PR → merge
- **Conventional Commits** (`feat:`, `fix:`, `chore:`, `docs:`, …); commity jsou
  ucelené smysluplné celky práce
- každý PR musí projít CI (`build.yml` — validace compose + markdown) před mergem
- PR review přes `@claude` mention / automaticky při otevření PR (`claude.yml`)
