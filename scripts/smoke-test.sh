#!/usr/bin/env bash
# Smoke test Dog Hotel — ověří celý tok end-to-end proti běžícímu systému.
#
#   1. token (hotel-admin přes direct access grant na frontend-web)
#   2. zákazník → pes → rezervace → finish → CompletedOrder v billingu (Kafka)
#   3. druhá rezervace → cancel s refundací → Refund v billingu (Kafka)
#   4. nepovolený přechod (finish zrušené rezervace) → 409
#   5. agregace v BFF (customer overview, reservation detail)
#
# Použití:  ./scripts/smoke-test.sh
# Potřebuje: curl, jq; systém běží (docker compose --profile services up -d)
# a v /etc/hosts je "127.0.0.1 keycloak".
# URL lze přepsat proměnnými prostředí (KEYCLOAK_URL, CUSTOMER_URL, …).

set -euo pipefail

KEYCLOAK_URL=${KEYCLOAK_URL:-http://keycloak:8090}
CUSTOMER_URL=${CUSTOMER_URL:-http://localhost:8081}
DOG_URL=${DOG_URL:-http://localhost:8082}
RESERVATION_URL=${RESERVATION_URL:-http://localhost:8083}
BILLING_URL=${BILLING_URL:-http://localhost:8084}
BFF_URL=${BFF_URL:-http://localhost:8080}
DH_USER=${DH_USER:-hotel-admin}
DH_PASSWORD=${DH_PASSWORD:-admin}
WAIT_SECONDS=${WAIT_SECONDS:-120}     # čekání na start služeb
EVENT_WAIT_SECONDS=${EVENT_WAIT_SECONDS:-30}  # čekání na zpracování Kafka eventu

if [ -t 1 ]; then G=$'\e[32m'; R=$'\e[31m'; Y=$'\e[33m'; N=$'\e[0m'; else G= R= Y= N=; fi
ok()   { echo "${G}✔${N} $*"; }
info() { echo "${Y}→${N} $*"; }
fail() { echo "${R}✘ $*${N}" >&2; exit 1; }

for cmd in curl jq; do
  command -v "$cmd" >/dev/null || fail "chybí '$cmd' (sudo apt install $cmd)"
done

TOKEN=""
BODY=""
STATUS=""

# call METHOD URL [JSON_BODY] — výsledek v $STATUS a $BODY
call() {
  local method=$1 url=$2 data=${3:-}
  local args=(-sS -o /tmp/dh-smoke-body.$$ -w '%{http_code}' -X "$method" "$url"
              -H "Authorization: Bearer $TOKEN" -H 'Accept: application/json')
  if [ -n "$data" ]; then
    args+=(-H 'Content-Type: application/json' -d "$data")
  fi
  STATUS=$(curl "${args[@]}") || STATUS=000
  BODY=$(cat /tmp/dh-smoke-body.$$ 2>/dev/null || true)
  rm -f /tmp/dh-smoke-body.$$
}

# expect KÓD POPIS — ověří HTTP status posledního call
expect() {
  local code=$1 what=$2
  if [ "$STATUS" != "$code" ]; then
    echo "$BODY" | jq . 2>/dev/null || echo "$BODY"
    fail "$what: čekáno HTTP $code, dostal jsem $STATUS"
  fi
}

# ------------------------------------------------------------- 0. start
info "Čekám na služby (max ${WAIT_SECONDS}s)…"
for svc in "bc-dh-customer $CUSTOMER_URL" "bc-dh-dog $DOG_URL" "bc-dh-reservation $RESERVATION_URL" \
           "bc-dh-billing $BILLING_URL" "bff-dog-hotel $BFF_URL"; do
  set -- $svc
  deadline=$((SECONDS + WAIT_SECONDS))
  until [ "$(curl -s "$2/actuator/health" | jq -r .status 2>/dev/null)" = "UP" ]; do
    [ $SECONDS -ge $deadline ] && fail "$1 ($2) není UP — zkontroluj: docker compose --profile services ps; docker compose logs --tail 60 $1"
    sleep 2
  done
  ok "$1 UP"
done

# ------------------------------------------------------------- 1. token
info "Token pro $DH_USER…"
TOKEN_RESPONSE=$(curl -sS -X POST "$KEYCLOAK_URL/realms/dog-hotel/protocol/openid-connect/token" \
  -d grant_type=password -d client_id=frontend-web \
  -d username="$DH_USER" -d password="$DH_PASSWORD") \
  || fail "Keycloak nedostupný na $KEYCLOAK_URL (je v /etc/hosts '127.0.0.1 keycloak'?)"
TOKEN=$(jq -r '.access_token // empty' <<<"$TOKEN_RESPONSE" 2>/dev/null || true)
[ -n "$TOKEN" ] || fail "nepodařilo se získat token — odpověď Keycloaku: $TOKEN_RESPONSE"
ok "token získán"

# ------------------------------------------------------------- 2. happy path
RUN_ID=$(date +%H%M%S)
call POST "$CUSTOMER_URL/api/customers" \
  "{\"name\":\"Smoke Test $RUN_ID\",\"phone\":\"+420777000000\",\"notes\":\"smoke-test\"}"
expect 201 "vytvoření zákazníka"
CUSTOMER_ID=$(jq -r .id <<<"$BODY")
ok "zákazník $CUSTOMER_ID"

call POST "$DOG_URL/api/dogs" \
  "{\"name\":\"Rex $RUN_ID\",\"customerId\":\"$CUSTOMER_ID\",\"breed\":\"Kříženec\"}"
expect 201 "vytvoření psa"
DOG_ID=$(jq -r .id <<<"$BODY")
ok "pes $DOG_ID"

FROM=$(date -d '+1 day' +%F); TO=$(date -d '+4 days' +%F)
reservation_json() {
  echo "{\"customerId\":\"$CUSTOMER_ID\",\"dogId\":\"$DOG_ID\",\"dateFrom\":\"$FROM\",\"dateTo\":\"$TO\",\"pricePerDay\":$1}"
}

# vytvoření rezervace volá customer/dog se servisním tokenem (client credentials)
call POST "$RESERVATION_URL/api/reservations" "$(reservation_json 500)"
[ "$STATUS" = 500 ] && info "HTTP 500 při vytvoření rezervace často = servisní token bez role ADMIN (403 z customer/dog) — viz docker compose logs bc-dh-reservation"
expect 201 "vytvoření rezervace"
RES1=$(jq -r .id <<<"$BODY")
[ "$(jq -r .status <<<"$BODY")" = PENDING ] || fail "nová rezervace není PENDING"
ok "rezervace $RES1 (PENDING, $FROM → $TO, 500/den)"

call POST "$RESERVATION_URL/api/reservations/$RES1/finish"
expect 200 "finish rezervace"
[ "$(jq -r .status <<<"$BODY")" = FINISHED ] || fail "rezervace po finish není FINISHED"
ok "rezervace $RES1 FINISHED"

# wait_billing RESOURCE RESERVATION_ID — čeká, až billing zpracuje Kafka event
wait_billing() {
  local resource=$1 rid=$2 deadline=$((SECONDS + EVENT_WAIT_SECONDS))
  while :; do
    call GET "$BILLING_URL/api/$resource?customerId=$CUSTOMER_ID&size=50"
    if [ "$STATUS" = 200 ]; then
      RECORD=$(jq -c --arg r "$rid" '.content[] | select(.reservationId == $r)' <<<"$BODY")
      [ -n "$RECORD" ] && return 0
    fi
    [ $SECONDS -ge $deadline ] && fail "billing nezaznamenal $resource pro $rid do ${EVENT_WAIT_SECONDS}s — docker compose logs bc-dh-billing"
    sleep 2
  done
}

wait_billing completed-orders "$RES1"
ok "CompletedOrder: totalPrice=$(jq -r .totalPrice <<<"$RECORD"), zákazník=$(jq -r .customerName <<<"$RECORD"), pes=$(jq -r .dogName <<<"$RECORD")"
[ "$(jq -r .customerName <<<"$RECORD")" != null ] || info "customerName je null — obohacení jmen selhalo (servisní token billingu?)"

# ------------------------------------------------------------- 3. cancel + refund
call POST "$RESERVATION_URL/api/reservations" "$(reservation_json 400)"
expect 201 "vytvoření druhé rezervace"
RES2=$(jq -r .id <<<"$BODY")
call POST "$RESERVATION_URL/api/reservations/$RES2/cancel" '{"refundAmount":200}'
expect 200 "zrušení rezervace"
[ "$(jq -r .status <<<"$BODY")" = CANCELLED ] || fail "rezervace po cancel není CANCELLED"
ok "rezervace $RES2 CANCELLED s refundací 200"

wait_billing refunds "$RES2"
ok "Refund: refundAmount=$(jq -r .refundAmount <<<"$RECORD")"

# ------------------------------------------------------------- 4. nepovolený přechod
call POST "$RESERVATION_URL/api/reservations/$RES2/finish"
expect 409 "finish zrušené rezervace"
ok "finish zrušené rezervace → 409"

# ------------------------------------------------------------- 5. BFF agregace
call GET "$BFF_URL/api/customers/$CUSTOMER_ID/overview"
expect 200 "BFF customer overview"
ok "BFF overview zákazníka"
call GET "$BFF_URL/api/reservations/$RES1/detail"
expect 200 "BFF reservation detail"
ok "BFF detail rezervace"

echo
ok "${G}Smoke test prošel.${N}"
