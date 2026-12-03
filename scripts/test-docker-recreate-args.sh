#!/bin/sh
# Unit tests for build_docker_create_args (no Docker daemon required).
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
ROOT_DIR=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
# shellcheck source=lib/server-names.sh
. "$ROOT_DIR/lib/server-names.sh"
# shellcheck source=lib/docker-recreate.sh
. "$ROOT_DIR/lib/docker-recreate.sh"

failed=0
pass() { printf 'PASS %s\n' "$1"; }
fail() { printf 'FAIL %s: %s\n' "$1" "$2"; failed=$((failed + 1)); }

if ! command -v jq >/dev/null 2>&1; then
  fail "jq" "jq is required"
  exit 1
fi

tmpdir=$(mktemp -d)
inspect="$tmpdir/inspect.json"
cat > "$inspect" <<'EOF'
[
  {
    "Name": "/GluetunVPN",
    "Config": {
      "Image": "qmcgaw/gluetun:v3.41.1",
      "Env": [
        "VPN_SERVICE_PROVIDER=custom",
        "VPN_TYPE=wireguard",
        "SERVER_NAMES=amsterdam441",
        "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
      ],
      "Cmd": null,
      "Entrypoint": ["/gluetun-entrypoint"],
      "Labels": {
        "net.unraid.docker.managed": "dockerman"
      },
      "User": "",
      "WorkingDir": "",
      "Hostname": "GluetunVPN",
      "StopSignal": "SIGTERM",
      "StopTimeout": 10,
      "Healthcheck": null
    },
    "HostConfig": {
      "NetworkMode": "bridge",
      "Binds": ["/mnt/cache/appdata/gluetun:/gluetun:rw"],
      "PortBindings": {},
      "RestartPolicy": {"Name": "unless-stopped", "MaximumRetryCount": 0},
      "Privileged": false,
      "CapAdd": ["NET_ADMIN"],
      "CapDrop": null,
      "Devices": [
        {
          "PathOnHost": "/dev/net/tun",
          "PathInContainer": "/dev/net/tun",
          "CgroupPermissions": "rwm"
        }
      ],
      "Dns": null,
      "ExtraHosts": null,
      "SecurityOpt": null,
      "Sysctls": null,
      "Ulimits": null,
      "Tmpfs": null,
      "Init": null,
      "ReadonlyRootfs": false,
      "Runtime": "",
      "ShmSize": 67108864,
      "Memory": 0,
      "NanoCpus": 0,
      "PidMode": "",
      "IpcMode": "private",
      "UTSMode": "",
      "CgroupnsMode": "private",
      "LogConfig": {"Type": "json-file", "Config": {}},
      "Mounts": null
    },
    "Mounts": []
  }
]
EOF

args=$(build_docker_create_args "$inspect" "Server-12642-7a" "")
eval "set -- $args"

found_server=0
found_old=0
found_name=0
found_cap=0
found_device=0
found_bind=0
found_image=0
found_restart=0
prev=""
for arg in "$@"; do
  case "$prev" in
    -e)
      case "$arg" in
        SERVER_NAMES=Server-12642-7a) found_server=1 ;;
        SERVER_NAMES=amsterdam441) found_old=1 ;;
      esac
      ;;
    --name) [ "$arg" = "GluetunVPN" ] && found_name=1 ;;
    --cap-add) [ "$arg" = "NET_ADMIN" ] && found_cap=1 ;;
    --device) [ "$arg" = "/dev/net/tun:/dev/net/tun:rwm" ] && found_device=1 ;;
    -v) [ "$arg" = "/mnt/cache/appdata/gluetun:/gluetun:rw" ] && found_bind=1 ;;
    --restart) [ "$arg" = "unless-stopped" ] && found_restart=1 ;;
  esac
  [ "$arg" = "qmcgaw/gluetun:v3.41.1" ] && found_image=1
  prev="$arg"
done

[ "$found_server" -eq 1 ] && pass "create args set new SERVER_NAMES" || fail "create args set new SERVER_NAMES" "args=$args"
[ "$found_old" -eq 0 ] && pass "create args drop old SERVER_NAMES" || fail "create args drop old SERVER_NAMES" "args=$args"
[ "$found_name" -eq 1 ] && pass "create args preserve name" || fail "create args preserve name" "args=$args"
[ "$found_cap" -eq 1 ] && pass "create args preserve NET_ADMIN" || fail "create args preserve NET_ADMIN" "args=$args"
[ "$found_device" -eq 1 ] && pass "create args preserve tun device" || fail "create args preserve tun device" "args=$args"
[ "$found_bind" -eq 1 ] && pass "create args preserve bind mount" || fail "create args preserve bind mount" "args=$args"
[ "$found_restart" -eq 1 ] && pass "create args preserve restart policy" || fail "create args preserve restart policy" "args=$args"
[ "$found_image" -eq 1 ] && pass "create args preserve image" || fail "create args preserve image" "args=$args"

args=$(build_docker_create_args "$inspect" "" "container:GluetunVPN")
eval "set -- $args"
found_net=0
found_hostname=0
prev=""
for arg in "$@"; do
  if [ "$prev" = "--network" ] && [ "$arg" = "container:GluetunVPN" ]; then
    found_net=1
  fi
  if [ "$prev" = "--hostname" ]; then
    found_hostname=1
  fi
  prev="$arg"
done
[ "$found_net" -eq 1 ] && pass "create args honor network override" || fail "create args honor network override" "args=$args"
[ "$found_hostname" -eq 0 ] && pass "container network omits hostname" || fail "container network omits hostname" "args=$args"

# Unraid dependents always have Hostname set; DNS/extra hosts/ports must also be stripped.
dep_inspect="$tmpdir/dep.json"
cat > "$dep_inspect" <<'EOF'
[
  {
    "Name": "/qbittorrent",
    "Config": {
      "Image": "lscr.io/linuxserver/qbittorrent:latest",
      "Env": ["PUID=99"],
      "Cmd": null,
      "Entrypoint": ["/init"],
      "Labels": {"net.unraid.docker.managed": "dockerman"},
      "User": "",
      "WorkingDir": "",
      "Hostname": "qbittorrent",
      "StopSignal": "SIGTERM",
      "StopTimeout": 10,
      "Healthcheck": null
    },
    "HostConfig": {
      "NetworkMode": "container:oldgluetunid",
      "Binds": ["/mnt/cache/appdata/qbittorrent:/config:rw"],
      "PortBindings": {"8080/tcp": [{"HostIp": "", "HostPort": "8080"}]},
      "RestartPolicy": {"Name": "unless-stopped", "MaximumRetryCount": 0},
      "Privileged": false,
      "CapAdd": null,
      "CapDrop": null,
      "Devices": null,
      "Dns": ["1.1.1.1"],
      "ExtraHosts": ["foo:1.2.3.4"],
      "SecurityOpt": null,
      "Sysctls": null,
      "Ulimits": null,
      "Tmpfs": null,
      "Init": null,
      "ReadonlyRootfs": false,
      "Runtime": "",
      "ShmSize": 0,
      "Memory": 0,
      "NanoCpus": 0,
      "PidMode": "",
      "IpcMode": "private",
      "UTSMode": "",
      "CgroupnsMode": "",
      "LogConfig": {"Type": "json-file", "Config": {}},
      "Mounts": null
    },
    "Mounts": []
  }
]
EOF

args=$(build_docker_create_args "$dep_inspect" "" "container:GluetunVPN")
eval "set -- $args"
found_net=0
found_hostname=0
found_dns=0
found_add_host=0
found_publish=0
found_name=0
prev=""
for arg in "$@"; do
  case "$prev" in
    --network) [ "$arg" = "container:GluetunVPN" ] && found_net=1 ;;
    --hostname) found_hostname=1 ;;
    --dns) found_dns=1 ;;
    --add-host) found_add_host=1 ;;
    -p) found_publish=1 ;;
    --name) [ "$arg" = "qbittorrent" ] && found_name=1 ;;
  esac
  prev="$arg"
done
[ "$found_name" -eq 1 ] && pass "dependent create keeps name" || fail "dependent create keeps name" "args=$args"
[ "$found_net" -eq 1 ] && pass "dependent create uses container network" || fail "dependent create uses container network" "args=$args"
[ "$found_hostname" -eq 0 ] && pass "dependent create omits hostname" || fail "dependent create omits hostname" "args=$args"
[ "$found_dns" -eq 0 ] && pass "dependent create omits dns" || fail "dependent create omits dns" "args=$args"
[ "$found_add_host" -eq 0 ] && pass "dependent create omits add-host" || fail "dependent create omits add-host" "args=$args"
[ "$found_publish" -eq 0 ] && pass "dependent create omits published ports" || fail "dependent create omits published ports" "args=$args"

# Bridge/provider recreate must still keep hostname.
args=$(build_docker_create_args "$inspect" "Server-12642-7a" "")
eval "set -- $args"
found_hostname=0
prev=""
for arg in "$@"; do
  if [ "$prev" = "--hostname" ] && [ "$arg" = "GluetunVPN" ]; then
    found_hostname=1
  fi
  prev="$arg"
done
[ "$found_hostname" -eq 1 ] && pass "bridge create keeps hostname" || fail "bridge create keeps hostname" "args=$args"

rm -rf "$tmpdir"

if [ "$failed" -ne 0 ]; then
  printf '%s test(s) failed\n' "$failed" >&2
  exit 1
fi

printf 'All docker-recreate arg tests passed\n'
