#!/bin/bash
# Run against a locally built all-in-one image. All volumes belong to this test.
set -euo pipefail
image=${1:?usage: smoke.sh <image>}
container='' data='' pgdata='' network='' postgres='' redis=''
cleanup() {
    if [[ -n $container ]]; then docker rm -fv "$container" >/dev/null; fi
    if [[ -n $postgres ]]; then docker rm -fv "$postgres" >/dev/null; fi
    if [[ -n $redis ]]; then docker rm -fv "$redis" >/dev/null; fi
    if [[ -n $network ]]; then docker network rm "$network" >/dev/null; fi
    if [[ -n $data ]]; then docker volume rm "$data" >/dev/null; fi
    if [[ -n $pgdata ]]; then docker volume rm "$pgdata" >/dev/null; fi
}
trap cleanup EXIT
data=$(docker volume create)
pgdata=$(docker volume create)
export SECRET_KEY BOOTSTRAP_TOKEN REDIS_PASSWORD
SECRET_KEY=$(openssl rand -hex 32)
BOOTSTRAP_TOKEN=$(openssl rand -hex 24)
REDIS_PASSWORD=$(openssl rand -hex 24)

start() {
    local kael=$1
    shift
    container=$(docker run -d --pull=never -e SECRET_KEY -e BOOTSTRAP_TOKEN -e REDIS_PASSWORD \
        -e CORE_WORKER=1 -e KAEL_ENABLED="$kael" "$@" "$image")
    local path deadline=$((SECONDS + 360))
    local endpoints=(koko/chen/healthy)
    if [[ $kael == 1 ]]; then endpoints+=(kael/health/ready); fi
    for path in "${endpoints[@]}"; do
        until docker exec "$container" curl -fsS --max-time 3 "http://localhost/$path" 2>/dev/null | grep -q '"status"'; do
            if [[ $(docker inspect -f '{{.State.Running}}' "$container") != true || $SECONDS -ge $deadline ]]; then
                echo "Timed out waiting for /$path" >&2
                docker logs --tail 40 "$container" >&2
                return 1
            fi
            sleep 2
        done
    done
}

stop() {
    docker stop -t 90 "$container" >/dev/null
    [[ $(docker inspect -f '{{.State.ExitCode}}' "$container") == 0 ]]
    docker rm -v "$container" >/dev/null
    container=
}

internal=(--network none -v "$data:/opt/data" -v "$pgdata:/var/lib/postgresql")
echo "Testing bundled storage with Kael enabled"
start 1 "${internal[@]}"
docker exec "$container" bash -ec '
    grep -qx s6-svscan /proc/1/comm
    for srv in postgresql redis cron core koko guacd guacd-log kael web; do
        test "$(/command/s6-svstat -o up /run/service/$srv)" = true
    done
    test -s /opt/koko/server.key && test -s /opt/koko/server.crt
    test -f /opt/koko/data/logs/guacd/current
    # Select RDP to exercise the guacd protocol plugin without a remote desktop.
    exec 3<>/dev/tcp/127.0.0.1/4822
    printf "6.select,3.rdp;" >&3
    IFS= read -r -t 5 -N 7 reply <&3
    [[ $reply == "4.args," ]]
    exec 3>&-
    curl -fsS http://localhost/koko/chen/api/v1/capabilities | grep -q managed
    mkdir -p /opt/data/chen
    touch /opt/data/chen/legacy
    REDISCLI_AUTH="$REDIS_PASSWORD" redis-cli SET smoke:volume persisted | grep -qx OK
    chmod 0700 /opt/data
'
key=$(docker exec "$container" sha256sum /opt/kael/data/keys/.access_key)
stop
echo "Testing volume reuse with Kael disabled"
start 0 "${internal[@]}"
docker exec "$container" sh -ec '
    test "$(/command/s6-svstat -o up /run/service/kael)" = false
    test ! -e /etc/nginx/includes/kael.conf
    REDISCLI_AUTH="$REDIS_PASSWORD" redis-cli --raw GET smoke:volume | grep -qx persisted
    test -e /opt/data/chen/legacy
'
[[ $(docker exec "$container" sha256sum /opt/kael/data/keys/.access_key) == "$key" ]]
stop

# Use isolated, disposable storage servers and a fresh application volume.
# These fixture images can be preloaded for offline runs.
echo "Testing external PostgreSQL and Redis"
network=$(docker network create --internal "allinone-smoke-${data:0:12}")
export POSTGRES_PASSWORD
POSTGRES_PASSWORD=$(openssl rand -hex 24)
postgres=$(docker run -d --network "$network" --network-alias db -e POSTGRES_DB=jumpserver \
    -e POSTGRES_PASSWORD postgres:17-alpine)
redis=$(docker run -d --network "$network" --network-alias cache -e REDIS_PASSWORD redis:7-alpine \
    sh -ec 'exec redis-server --requirepass "$REDIS_PASSWORD"')
start 0 --network "$network" -e DB_HOST=db -e DB_PASSWORD="$POSTGRES_PASSWORD" -e REDIS_HOST=cache
docker exec "$container" sh -ec '
    for srv in postgresql redis; do
        test "$(/command/s6-svstat -o up /run/service/$srv)" = false
    done
    REDISCLI_AUTH="$REDIS_PASSWORD" redis-cli -h cache ping | grep -qx PONG
'
stop
