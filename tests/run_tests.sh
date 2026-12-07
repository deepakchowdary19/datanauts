#!/bin/sh
# End-to-end test suite in disposable Docker resources; never uses the app database.
set -eu
repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tag="blood-bank-test-$(date +%s)-$$"
network="${tag}-network"
db="${tag}-db"
api="${tag}-api"
image="${tag}-api-image"
network_created=false
db_created=false
api_created=false
image_created=false
cleanup() {
  if "$api_created"; then docker rm -fv "$api" >/dev/null 2>&1 || true; fi
  if "$db_created"; then docker rm -fv "$db" >/dev/null 2>&1 || true; fi
  if "$network_created"; then docker network rm "$network" >/dev/null 2>&1 || true; fi
  if "$image_created"; then docker image rm "$image" >/dev/null 2>&1 || true; fi
}
trap cleanup EXIT HUP INT TERM

printf 'Starting isolated test database and API...\n'
docker network create "$network" >/dev/null
network_created=true
docker run -d --name "$db" --network "$network" \
  -e POSTGRES_USER=postgres -e POSTGRES_PASSWORD=isolated_test -e POSTGRES_DB=blood_bank \
  -v "$repo_dir/database:/docker-entrypoint-initdb.d:ro" \
  -v "$repo_dir/tests:/tests:ro" postgres:16-alpine >/dev/null
db_created=true

attempt=0
until docker logs "$db" 2>&1 | grep -q 'PostgreSQL init process complete'; do
  attempt=$((attempt + 1))
  if [ "$attempt" -ge 60 ] || [ "$(docker inspect -f '{{.State.Running}}' "$db" 2>/dev/null || true)" != true ]; then
    docker logs "$db" >&2
    printf 'Test database failed to initialize.\n' >&2
    exit 1
  fi
  sleep 1
done
docker build -q -t "$image" "$repo_dir/api" >/dev/null
image_created=true
docker run -d --name "$api" --network "$network" \
  -e PGHOST="$db" -e PGPORT=5432 -e PGDATABASE=blood_bank -e PGUSER=postgres -e PGPASSWORD=isolated_test -e PORT=4000 \
  -v "$repo_dir/tests:/workspace/tests:ro" "$image" >/dev/null
api_created=true
docker exec "$api" ln -s /app /workspace/api
attempt=0
until docker exec "$api" node -e 'fetch("http://localhost:4000/api/health").then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))' >/dev/null 2>&1; do
  attempt=$((attempt + 1))
  if [ "$attempt" -ge 30 ]; then docker logs "$api" >&2; printf 'Test API did not start.\n' >&2; exit 1; fi
  sleep 1
done

printf '\nDatabase integrity, queries, and reporting\n'
docker exec "$db" psql -X -v ON_ERROR_STOP=1 -U postgres -d blood_bank -f /tests/database_behavior.sql
printf '\nLow-stock sample data\n'
docker exec "$db" psql -X -v ON_ERROR_STOP=1 -U postgres -d blood_bank -f /tests/low_stock_demo_check.sql

printf '\nManagement workflows\n'
docker exec "$db" psql -X -v ON_ERROR_STOP=1 -U postgres -d blood_bank -f /tests/management_scenarios.sql
printf '\nLarge sample dataset\n'
docker exec "$db" psql -X -v ON_ERROR_STOP=1 -U postgres -d blood_bank -f /tests/large_sample_data_check.sql
printf '\nConcurrent and API workflows\n'
for test_file in management_concurrency.mjs portal_multi_unit.mjs donation_appointments.mjs appointment_allocation.mjs; do
  docker exec -e "MANAGEMENT_TEST_DATABASE_URL=postgresql://postgres:isolated_test@$db:5432/blood_bank" \
    -e "PORTAL_TEST_DATABASE_URL=postgresql://postgres:isolated_test@$db:5432/blood_bank" \
    -e PORTAL_TEST_API_URL=http://localhost:4000/api "$api" node "/workspace/tests/$test_file"
done
printf '\nAll tests passed. Disposable containers and network will be removed.\n'
