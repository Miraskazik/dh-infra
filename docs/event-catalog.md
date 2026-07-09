# Dog Hotel — Katalog Kafka eventů

Konvence pojmenování topiců: `dh.<domena>.<udalost>`.

Jediným producentem eventů v systému je **`bc-dh-reservation`**. Kafka se používá
výhradně pro toky směrem k billingu; ostatní komunikace je synchronní (REST).

Klíč zpráv: `reservationId` (string UUID). Serializace: JSON (UTF-8).
Konzumace musí být **idempotentní** — `bc-dh-billing` má unikátní constraint na
`reservationId`, redelivery nesmí vytvořit duplicitní záznam.

---

## `dh.reservation.finished`

| | |
|---|---|
| **Producent** | `bc-dh-reservation` — při přechodu rezervace do stavu `FINISHED` |
| **Konzument** | `bc-dh-billing` — vytvoří záznam `CompletedOrder` (jména dotáhne přes `bc-dh-customer-api` / `bc-dh-dog-api`, `totalPrice = durationDays × pricePerDay`) |

Payload:

```json
{
  "reservationId": "5f0e8c9a-1b2c-4d3e-9f4a-5b6c7d8e9f0a",
  "dogId": "0a1b2c3d-4e5f-6a7b-8c9d-0e1f2a3b4c5d",
  "customerId": "9e8d7c6b-5a4f-3e2d-1c0b-9a8f7e6d5c4b",
  "dateFrom": "2026-07-01",
  "dateTo": "2026-07-10",
  "pricePerDay": 350.00
}
```

`pricePerDay` je **snapshot** ceny psa z okamžiku vytvoření rezervace.

---

## `dh.reservation.refunded`

| | |
|---|---|
| **Producent** | `bc-dh-reservation` — při zrušení rezervace **pouze pokud** došlo k refundaci (`refundAmount > 0`); běžné zrušení bez refundace žádný event nepublikuje |
| **Konzument** | `bc-dh-billing` — vytvoří záznam `Refund` (jména dotáhne synchronně) |

Payload:

```json
{
  "reservationId": "5f0e8c9a-1b2c-4d3e-9f4a-5b6c7d8e9f0a",
  "dogId": "0a1b2c3d-4e5f-6a7b-8c9d-0e1f2a3b4c5d",
  "customerId": "9e8d7c6b-5a4f-3e2d-1c0b-9a8f7e6d5c4b",
  "refundAmount": 1750.00,
  "cancelledAt": "2026-07-05T14:30:00Z"
}
```

---

## Změny katalogu

Nový event = PR do tohoto repa (aktualizace katalogu) + PR do producenta/konzumenta.
Payload eventů se smí rozšiřovat jen zpětně kompatibilně (přidání optional pole);
breaking změna = nový topic.
