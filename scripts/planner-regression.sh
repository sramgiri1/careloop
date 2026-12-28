#!/bin/bash
# Run only against a dedicated disposable database and simulator.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
export PORT="${CARELOOP_TEST_PORT:-3000}"
if ! [[ "$PORT" =~ ^[1-9][0-9]{3,4}$ ]] || (( PORT < 1024 || PORT > 65535 )); then
  echo "Invalid CARELOOP_TEST_PORT" >&2
  exit 1
fi
export CARELOOP_TEST_PORT="$PORT"
if curl -s --max-time 2 "http://127.0.0.1:$PORT/health" >/dev/null; then
  echo "Port $PORT is already occupied. Refusing to seed or use an existing service." >&2
  exit 1
fi
for dir in /opt/homebrew/opt/postgresql@{16,17,15,14,18}/bin /usr/local/opt/postgresql@{16,17,15,14,18}/bin; do
  if [[ -x "$dir/initdb" ]]; then export PATH="$dir:$PATH"; break; fi
done
command -v initdb || { echo 'A local PostgreSQL installation is required.'; exit 1; }
scratch=$(mktemp -d /tmp/planner.XXXXXXXX)
api=''
cleanup() {
  if [[ -n "$api" ]]; then kill "$api" 2>/dev/null || true; fi
  pg_ctl -D "$scratch/db" -m fast stop >/dev/null 2>&1 || true
  rm -rf "$scratch"
}
trap cleanup EXIT
export NODE_ENV=test DISABLE_SCHEDULER=true
export AUTH_TOKEN_SECRET="$(openssl rand -hex 32)" RESEND_API_KEY='' APNS_KEY_ID='' APNS_KEY='' APNS_TEAM_ID=''
export CARELOOP_DEMO_PASSWORD='DemoCare123!'
export DATABASE_URL="postgresql://planner@127.0.0.1:55471/postgres"
initdb -U planner --auth-host=reject --auth-local=trust -D "$scratch/db" >/dev/null
# A random credential limits access while the test database is running.
password=$(openssl rand -hex 24)
pg_ctl -D "$scratch/db" -l "$scratch/postgres.log" -o "-p 55471 -h '' -k $scratch" -w start
psql -h "$scratch" -p 55471 -U planner -d postgres -v ON_ERROR_STOP=1 -c "ALTER ROLE planner PASSWORD '$password'" >/dev/null
pg_ctl -D "$scratch/db" -m fast -w stop
echo 'host all planner 127.0.0.1/32 scram-sha-256' > "$scratch/pg_hba"
cat "$scratch/db/pg_hba.conf" >> "$scratch/pg_hba"
mv "$scratch/pg_hba" "$scratch/db/pg_hba.conf"
pg_ctl -D "$scratch/db" -l "$scratch/postgres.log" -o "-p 55471 -h 127.0.0.1 -k $scratch" -w start
export DATABASE_URL="postgresql://planner:$password@127.0.0.1:55471/postgres"
npx --no-install prisma generate
npx --no-install prisma db push --skip-generate
npm run qa:seed:showcase > "$scratch/seed.log"
node src/index.js >"$scratch/api.log" 2>&1 &
api=$!
for attempt in {1..45}; do
  if curl --fail -s "http://127.0.0.1:$PORT/health" >/dev/null; then break; fi
  sleep 1
done
kill -0 "$api"
curl -fsS "http://127.0.0.1:$PORT/health" >/dev/null
CARELOOP_FULL_REGRESSION=1 bash scripts/check-planner.sh
