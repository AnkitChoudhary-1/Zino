#!/usr/bin/env bash
# Invoked via EC2 Instance Connect by deploy-api.ps1.
set -euo pipefail
deploy() {
umask 077
version=$1 sha=$2 hash=$3
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $sha =~ ^[a-f0-9]{40}$ && $hash =~ ^[a-f0-9]{64}$ ]]
cd /opt/zino
exec 9>/run/lock/zino-deploy.lock
flock -n 9 || exit 1
archive=/home/ubuntu/backend-$sha.tar.gz
stamp=$(date -u +%Y%m%dT%H%M%SZ)
save=/opt/zino/backups/$stamp
mkdir -p "$save/new"
mv "$archive" "$save/source.tar.gz"
echo "$hash  $save/source.tar.gz" | sha256sum -c -
tar --no-same-owner -xzf "$save/source.tar.gz" -C "$save/new"
test -f "$save/new/backend/migrations/025_delivery_receipts.sql"
test "$(docker inspect -f '{{.State.Health.Status}}' zino-api-1)" = healthy
docker tag "$(docker inspect -f '{{.Image}}' zino-api-1)" "zino-api:rollback-$stamp"
cp -a docker-compose.yml "$save/compose.yml"
echo "Building API $version from $sha; backup: $save"
if ! docker build --build-arg VERSION="$version" --build-arg COMMIT="$sha" -t "zino-api:$sha" "$save/new" >"$save/build.log" 2>&1; then
  tail -n 18 "$save/build.log"
  exit 1
fi
docker compose exec -T db sh -ec 'pg_dump -Fc -U "$POSTGRES_USER" -d "$POSTGRES_DB"' >"$save/db.dump"
docker compose exec -T db pg_restore --list <"$save/db.dump" >/dev/null
echo 'Database backup checked.'
rollback() {
  trap - ERR
  echo "Restoring previous API from $save. Database migrations are retained."
  cp -a "$save/compose.yml" docker-compose.yml
  if [[ -d $save/src ]]; then
    if [[ -d src ]]; then mv src "$save/failed"; fi
    mv "$save/src" src
  fi
  docker tag "zino-api:rollback-$stamp" zino-api:latest
  docker compose up -d --no-deps --no-build --force-recreate api
  exit 1
}
trap rollback ERR
mv src "$save/src"
mv "$save/new" src
# Use the SQL embedded in this build. Leave the existing env file and mounts intact.
sed -i -E "s/^( +VERSION:) .*/\1 \"$version\"/;s/^( +COMMIT:) .*/\1 \"$sha\"/;s|^( +MIGRATIONS_DIR:) .*|\1 \"\"|" docker-compose.yml
docker compose config --quiet
docker tag "zino-api:$sha" zino-api:latest
docker compose up -d --no-build --no-deps --force-recreate api
base=https://16.4.64.9.sslip.io
curl -fsS --retry 8 --retry-delay 2 --retry-all-errors --max-time 8 "$base/readyz" -o "$save/readiness.json"
python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); sys.exit(0 if r.get("status")=="ready" and r.get("database")=="ok" and r.get("media")=="configured" else 1)' "$save/readiness.json"
curl -fsS --max-time 8 "$base/version" | python3 -c 'import json,sys; v=json.load(sys.stdin); sys.exit(0 if v["commit"]==sys.argv[1] and v["version"]==sys.argv[2] else 1)' "$sha" "$version"
docker compose exec -T db sh -ec 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Atc "select count(*),max(name) from schema_migrations"'
trap - ERR
echo "Deployed $sha. Rollback image: zino-api:rollback-$stamp"
}
# Compose forwards stdin to containers. Keep it separate from the SSH script.
deploy "$@" </dev/null
