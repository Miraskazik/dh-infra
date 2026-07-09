# Dog Hotel — Architektura systému

## Styl

Mikroslužby, **polyrepo** — každá komponenta má vlastní GitHub repozitář a vlastní CI.

## Stack

Java 25 · Spring Boot 4.1.0 (Spring Framework 7, Jakarta EE 11, Jackson 3) · Maven ·
PostgreSQL (database-per-service) · Kafka (KRaft) · Keycloak.

## Komponenty

| Repo | Účel |
|---|---|
| [`dh-infra`](https://github.com/Miraskazik/dh-infra) | docker-compose celého systému, Kafka event katalog, systémová dokumentace |
| [`bff-dog-hotel`](https://github.com/Miraskazik/bff-dog-hotel) | BFF vrstva — jediný vstupní bod pro frontend, agreguje volání na BC |
| [`bc-dh-auth`](https://github.com/Miraskazik/bc-dh-auth) | Keycloak konfigurace (realm `dog-hotel`, klienti, role) — bez vlastní Spring aplikace |
| [`bc-dh-customer`](https://github.com/Miraskazik/bc-dh-customer) + [`bc-dh-customer-api`](https://github.com/Miraskazik/bc-dh-customer-api) | zákazníci (majitelé psů) + API kontrakt |
| [`bc-dh-dog`](https://github.com/Miraskazik/bc-dh-dog) + [`bc-dh-dog-api`](https://github.com/Miraskazik/bc-dh-dog-api) | psi a jejich profily + API kontrakt |
| [`bc-dh-reservation`](https://github.com/Miraskazik/bc-dh-reservation) + [`bc-dh-reservation-api`](https://github.com/Miraskazik/bc-dh-reservation-api) | správa rezervací/pobytů + API kontrakt |
| [`bc-dh-billing`](https://github.com/Miraskazik/bc-dh-billing) + [`bc-dh-billing-api`](https://github.com/Miraskazik/bc-dh-billing-api) | fakturace (dokončené zakázky, refundace) + API kontrakt |

## Klíčová rozhodnutí

- **Databáze:** database-per-service; každá BC má vlastní PostgreSQL instanci
  (kontejner v tomto repu). Žádné sdílení schémat mezi službami.
- **Synchronní komunikace:** REST; klient = Spring **HTTP Interface**
  (`@HttpExchange` + `RestClient`), nikoli Feign (maintenance mode). Base-url a
  timeouty per konzument přes Spring Boot properties.
- **Asynchronní komunikace:** **Kafka** (spring-kafka) — cíleně jen pro toky směrem
  k billingu; jediný zdroj eventů je `bc-dh-reservation`. Katalog eventů:
  [event-catalog.md](event-catalog.md). Topic naming: `dh.<domena>.<udalost>`.
- **Agregace dat:** skládání dat z více BC (detail zákazníka + psi + rezervace) dělá
  **BFF** synchronními voláními; BC si nedrží kopie cizích dat (žádné read modely).
- **Historie dat:** doménové entity (zákazník, pes) se nikdy fyzicky nemažou —
  **soft delete** (`deletedAt` timestamp); DELETE endpoint jen nastaví příznak,
  běžné dotazy smazané záznamy filtrují.
- **Kontrakty — contract-first:**
  1. `openapi.yaml` se ručně edituje v příslušném `*-api` repu (změna API = PR do api repa);
  2. CI přes openapi-generator vygeneruje klienta (HTTP Interface/RestClient)
     a server stub (interfaces + DTO, delegate pattern);
  3. artefakt se publikuje do GitHub Packages (Maven), verzování SemVer;
  4. BC implementuje vygenerované server interfaces; konzumenti přidají dependency na klienta.
- **Auth:** Keycloak (realm `dog-hotel` v `bc-dh-auth`). User JWT z frontendu končí
  na **BFF**; interní volání služba→služba výhradně přes **client credentials**
  (confidential klienti se service accounty). Všechny BC i BFF jsou OAuth2 resource
  servery validující JWT.
- **API docs:** každá běžící BC vystavuje Swagger UI (springdoc); zdroj pravdy je
  spec v `*-api` repu.
- **Testy:** unit testy JUnit 5 + Mockito (bez Testcontainers).

## Topologie a porty

| Komponenta | Port (host) | Poznámka |
|---|---|---|
| `bff-dog-hotel` | 8080 | vstupní bod pro frontend |
| `bc-dh-customer` | 8081 | |
| `bc-dh-dog` | 8082 | |
| `bc-dh-reservation` | 8083 | Kafka producer |
| `bc-dh-billing` | 8084 | Kafka consumer |
| Keycloak | 8090 | realm `dog-hotel` |
| Kafka | 9092 (host) / 19092 (síť compose) | KRaft, single node |
| PostgreSQL customer | 5433 | db `customer` |
| PostgreSQL dog | 5434 | db `dog` |
| PostgreSQL reservation | 5435 | db `reservation` |
| PostgreSQL billing | 5436 | db `billing` |

## Toky

```text
frontend ── user JWT ──> bff-dog-hotel
                            │  client credentials
                            ├──> bc-dh-customer ──> PostgreSQL(customer)
                            ├──> bc-dh-dog ───────> PostgreSQL(dog)
                            ├──> bc-dh-reservation> PostgreSQL(reservation)
                            └──> bc-dh-billing ───> PostgreSQL(billing)

bc-dh-reservation ── validace při vytvoření (client credentials) ──> bc-dh-dog, bc-dh-customer
bc-dh-reservation ── Kafka: dh.reservation.finished / dh.reservation.refunded ──> bc-dh-billing
bc-dh-billing ── obohacení jmen (client credentials) ──> bc-dh-customer, bc-dh-dog
```
