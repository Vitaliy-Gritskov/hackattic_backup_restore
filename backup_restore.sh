#!/bin/bash

PG_USER="postgres"
PG_PASSWORD="passw0rd"
PG_DB="postgres"
PG_PORT=5432
PG_VERSION="17.6"

# Check access token
if [[ -z $ACCESS_TOKEN ]]; then
  echo "ERROR: set ACCESS_TOKEN environment variable (hackattic access token)"
  exit 1
fi

echo "Fetching JSON with dump..."
JSON_DUMP="$(pwd)/problem.json"
curl -sS "https://hackattic.com/challenges/backup_restore/problem?access_token=${ACCESS_TOKEN}" -o "$JSON_DUMP"

echo "Extracting and decoding dump..."
DUMP_BASE64=$(jq -r '.dump' "$JSON_DUMP")
DUMP_FILE="$(pwd)/dump.bin"
if [[ -z $DUMP_BASE64 || $DUMP_BASE64 == "null" ]]; then
  echo "No dump field in DUMP JSON"
  exit 1
fi
echo $DUMP_BASE64 | base64 --decode > $DUMP_FILE

echo "Starting temporary PostgreSQL in Docker..."
CONTAINER_NAME="temp_postgres"
PGPASSWORD=$PG_PASSWORD
docker run --name $CONTAINER_NAME --rm -e POSTGRES_PASSWORD="$PGPASSWORD" -e POSTGRES_USER="$PG_USER" -e POSTGRES_DB="$PG_DB" -p ${PG_PORT}:5432 -d postgres:$PG_VERSION > /dev/null

echo "Waiting for Postgres to be ready..."
for i in {1..10}; do
  if docker exec "$CONTAINER_NAME" pg_isready -U "$PG_USER" >/dev/null 2>&1; then
    echo "Postgres is ready"
    break
  fi
  echo "Postgres is not ready yet..."
  sleep 3
done
if ! docker exec "$CONTAINER_NAME" pg_isready -U "$PG_USER" >/dev/null 2>&1; then
  echo "Postgres didn't start in time"
  exit 1
fi

echo "Copying dump file into container..."
docker cp "$DUMP_FILE" "$CONTAINER_NAME":/dump.bin

echo "Restoring dump in container..."
docker exec -i "$CONTAINER_NAME" sh -c "gunzip -c /dump.bin | psql -U $PG_USER -d $PG_DB" >/dev/null 2>&1
RESTORE_STATUS=$?
if [[ $RESTORE_STATUS -ne 0 ]]; then
  echo "Restore failed"
  exit 1
fi
echo "Restore completed successfully"

echo "Querying ssn of alive criminals..."
SQL="SELECT json_build_object('alive_ssns', array_agg(ssn)) AS result FROM public.criminal_records WHERE status = 'alive';"
docker exec -i "$CONTAINER_NAME" psql -U "$PG_USER" -d "$PG_DB" -c "$SQL" --no-align --tuples-only > results.json
if [[ $? -ne 0 ]]; then
  echo "Query failed"
  exit 1
fi

echo "Submitting JSON: $(cat results.json)"
RESPONSE=$(curl -sS -X POST -H "Content-Type: application/json" -d "$(cat results.json)" "https://hackattic.com/challenges/backup_restore/solve?access_token=${ACCESS_TOKEN}")

echo "Response from server: $RESPONSE"

docker stop "$CONTAINER_NAME" > /dev/null
echo "Temporary Postgres container stopped"
echo "Done!"
