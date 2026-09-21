# dh-infra

Centrální infrastruktura systému **Dog Hotel** — docker-compose celého systému,
katalog Kafka eventů a systémová dokumentace.

- [Architektura systému](docs/architecture.md)
- [Katalog Kafka eventů](docs/event-catalog.md)

## Prerekvizity

- Docker + Docker Compose plugin
- Sesterská repa naklonovaná **vedle** `dh-infra` (kvůli importu realmu a buildům služeb):

  ```text
  ~/projekty/
  ├── dh-infra/
  ├── bc-dh-auth/          # realm-export.json pro Keycloak
  ├── bc-dh-customer/
  ├── bc-dh-dog/
  ├── bc-dh-reservation/
  ├── bc-dh-billing/
  └── bff-dog-hotel/
  ```

- Záznam v `/etc/hosts` (sjednocuje issuer JWT tokenů mezi hostem a kontejnery):

  ```text
  127.0.0.1 keycloak
  ```

- Pro build imagí služeb: Maven `~/.m2/settings.xml` s GitHub Packages tokenem
  (classic PAT se scope `read:packages`) — stahují se z něj `*-api` artefakty.
  Compose ho předá buildu jako BuildKit secret `m2_settings`; stejný soubor
  použije i Maven/IntelliJ při buildu služeb mimo Docker:

  ```xml
  <settings>
    <servers>
      <server>
        <id>github</id>
        <username>Miraskazik</username>
        <password>ghp_…</password>
      </server>
    </servers>
  </settings>
  ```

- Volitelně `.env` (dev defaulty secretů a hesel) — viz [.env.example](.env.example).

## Spuštění

Jen infrastruktura (Kafka, Keycloak, 4× PostgreSQL) — služby pak spouštíš z IDE:

```bash
docker compose up -d
```

Celý systém včetně kontejnerů služeb:

```bash
docker compose --profile services up -d --build
```

Zastavení: `docker compose --profile services down` (s `-v` smaže i data DB).

## Smoke test

Ověří celý tok end-to-end (token → zákazník → pes → rezervace → finish →
CompletedOrder v billingu; druhá rezervace → cancel s refundací → Refund) a
agregace v BFF. Potřebuje `curl` a `jq`, systém musí běžet:

```bash
./scripts/smoke-test.sh
```

Po změně realmu (`bc-dh-auth`) je potřeba Keycloak importovat znovu — import
proběhne jen pokud realm neexistuje: `docker compose rm -sf keycloak && docker compose up -d keycloak`.

## Porty

| Komponenta | URL / port | Swagger UI |
|---|---|---|
| BFF | <http://localhost:8080> | `/swagger-ui.html` |
| bc-dh-customer | <http://localhost:8081> | `/swagger-ui.html` |
| bc-dh-dog | <http://localhost:8082> | `/swagger-ui.html` |
| bc-dh-reservation | <http://localhost:8083> | `/swagger-ui.html` |
| bc-dh-billing | <http://localhost:8084> | `/swagger-ui.html` |
| Keycloak | <http://keycloak:8090> (admin `admin`/`admin` v dev) | — |
| Kafka | `localhost:9092` (host) / `kafka:19092` (compose síť) | — |
| PostgreSQL | `5433` customer · `5434` dog · `5435` reservation · `5436` billing | — |

Dev přihlašovací údaje DB: uživatel/heslo/db = jméno služby (`customer`/`customer`/`customer`, …).

## Keycloak

Realm `dog-hotel` se importuje automaticky při startu z
`../bc-dh-auth/realm-export.json`. Detaily (klienti, role, získání tokenu) v
[bc-dh-auth](https://github.com/Miraskazik/bc-dh-auth). Committed client secrety
jsou **jen pro lokální dev**; reálné hodnoty se předávají přes proměnné prostředí
(viz `.env.example`).

## CI

Workflow `build.yml` validuje `docker compose config` a markdown dokumenty na
každý PR a push do `main`. PR review zajišťuje `claude.yml` (`@claude` mention,
otevření PR) — vyžaduje repo secret `CLAUDE_CODE_OAUTH_TOKEN`.
