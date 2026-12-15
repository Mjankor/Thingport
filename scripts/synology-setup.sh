#!/bin/sh
# One-time setup for building and running Thingport from this checkout on a Synology NAS (DSM 7.2+, Container
# Manager). Run it over SSH from anywhere:  sh /volume1/docker/thingport/scripts/synology-setup.sh
#
# It fixes what makes docker-compose.yml fail on a Synology, and is safe to run again:
# - creates data/postgres and data/storage: Synology's Docker refuses to start a container whose bind-mounted host
#   folder is missing ("Bind mount failed ... does not exist"), where other Docker hosts create it;
# - writes .env from .env.example if there is none, with a random AUTH_SECRET and database password, PUID/PGID of
#   the user that owns this checkout, and the first free port from 8080 up as WEB_PORT (DSM's web server holds 80);
# - in an .env that's already there, replaces the published example AUTH_SECRET and moves WEB_PORT off 80. It never
#   changes POSTGRES_PASSWORD there: a database that has started keeps the password it was created with.
set -eu

fail() {
  printf '%s\n' "$*" >&2
  exit 1
}

random_hex() {
  if command -v openssl > /dev/null 2>&1; then
    openssl rand -hex "$1"
  else
    od -An -tx1 -N"$1" /dev/urandom | tr -d ' \n'
  fi
}

# Whether something listens on TCP port $1, read from /proc so it needs no netstat or ss (DSM lacks ss).
port_in_use() {
  hex=$(printf '%04X' "$1")
  cat /proc/net/tcp /proc/net/tcp6 2> /dev/null | awk -v port=":$hex" '
    NR > 1 && $4 == "0A" && substr($2, length($2) - 4) == port { found = 1 }
    END { exit found ? 0 : 1 }
  '
}

free_port() {
  port=8080
  while port_in_use "$port"; do
    port=$((port + 1))
    [ "$port" -le 8180 ] || fail "No free port between 8080 and 8180; set WEB_PORT in .env yourself."
  done
  printf '%s' "$port"
}

# Sets KEY=VALUE in .env, replacing the line if there is one.
set_env() {
  tmp=$(mktemp ./.env.XXXXXX)
  awk -v key="$1" -v value="$2" '
    index($0, key "=") == 1 { print key "=" value; done = 1; next }
    { print }
    END { if (!done) print key "=" value }
  ' .env > "$tmp"
  chmod 600 "$tmp"
  mv -- "$tmp" .env
}

env_value() {
  sed -n "s/^$1=//p" .env | tail -n 1
}

cd -- "$(dirname -- "$0")/.."
[ -f docker-compose.yml ] && [ -f .env.example ] || fail "Run this from a Thingport checkout (its scripts folder)."

# Thingport's files belong to whoever owns this checkout (the DSM user that copied it here), even when this is run
# with sudo or as root.
uid=$(stat -c %u . 2> /dev/null || id -u)
gid=$(stat -c %g . 2> /dev/null || id -g)

mkdir -p data/postgres data/storage
printf '%s\n' "Folders: data/postgres and data/storage are there."

example_secret=$(sed -n 's/^AUTH_SECRET=//p' .env.example)

if [ ! -f .env ]; then
  port=$(free_port)
  awk -v secret="$(random_hex 32)" -v password="$(random_hex 24)" -v port="$port" -v uid="$uid" -v gid="$gid" '
    /^AUTH_SECRET=/ { print "AUTH_SECRET=" secret; next }
    /^POSTGRES_PASSWORD=/ { print "POSTGRES_PASSWORD=" password; next }
    /^WEB_PORT=/ { print "WEB_PORT=" port; next }
    /^PUID=/ { print "PUID=" uid; next }
    /^PGID=/ { print "PGID=" gid; next }
    { print }
  ' .env.example > .env
  chmod 600 .env
  printf '%s\n' ".env: written with new secrets, PUID=$uid, PGID=$gid and WEB_PORT=$port."
else
  secret=$(env_value AUTH_SECRET)
  if [ -z "$secret" ] || [ "$secret" = "$example_secret" ] || [ "$secret" = "changeme-secret" ]; then
    set_env AUTH_SECRET "$(random_hex 32)"
    printf '%s\n' ".env: AUTH_SECRET was the public example; replaced with a random one (everyone signs in again)."
  fi
  port=$(env_value WEB_PORT)
  if [ -z "$port" ] || [ "$port" = "80" ] || [ "$port" = "443" ]; then
    port=$(free_port)
    set_env WEB_PORT "$port"
    printf '%s\n' ".env: WEB_PORT set to $port (DSM uses 80 and 443 itself)."
  fi
  if [ "$(env_value POSTGRES_PASSWORD)" = "change-this-password" ]; then
    printf '%s\n' ".env: POSTGRES_PASSWORD is still the example. Change it only before the first start:" \
      "      the database keeps the password it was created with."
  fi
fi

port=$(env_value WEB_PORT)
printf '\n%s\n' "Next, in Container Manager: Project -> Create, name it thingport, set the path to"
printf '  %s\n' "$PWD"
printf '%s\n' "and use the existing docker-compose.yml. Or over SSH, from that folder:" "  sudo docker compose up -d --build"
printf '%s\n' "Then open http://<NAS address>:$port and register: the first account becomes the admin."
