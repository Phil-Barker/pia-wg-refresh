#!/bin/sh
# Inspect-based container recreate helpers for native Docker / Unraid.
# Requires: docker CLI, jq. Source after lib/server-names.sh.

# Build a shell-quoted docker create argument list from inspect JSON.
# Args: inspect_json_file, optional_server_names, optional_network_mode_override
# Prints args suitable for: eval "set -- $(build_docker_create_args ...)"; docker create "$@"
build_docker_create_args() {
  inspect_file="$1"
  new_server="${2:-}"
  network_override="${3:-}"

  if ! command -v jq >/dev/null 2>&1; then
    echo "jq is required for container recreate" >&2
    return 1
  fi

  jq -r --arg server "$new_server" --arg net_override "$network_override" '
    .[0] as $c |

    # Environment with optional SERVER_NAMES replacement
    (
      ($c.Config.Env // [])
      | map(select(startswith("SERVER_NAMES=") | not))
      + (if ($server | length) > 0 then ["SERVER_NAMES=\($server)"] else [] end)
    ) as $env |

    # Network mode
    (
      if ($net_override | length) > 0 then $net_override
      else ($c.HostConfig.NetworkMode // "default")
      end
    ) as $network |

    # container: shares the provider net/UTS namespace. Docker rejects hostname,
    # DNS, extra hosts, and published ports with that mode (and host skips ports).
    ($network | startswith("container:")) as $container_net |
    ($container_net or $network == "host") as $skip_ports |

    [
      "--name", ($c.Name | ltrimstr("/")),
      "--network", $network,

      ($env[] | ("-e", .)),

      (($c.Config.Labels // {}) | to_entries[] | ("--label", "\(.key)=\(.value)")),

      (($c.HostConfig.Binds // [])[] | ("-v", .)),

      (
        ($c.HostConfig.Mounts // [])[] |
        select(.Type == "volume") |
        (
          "type=volume,source=\(.Source),destination=\(.Target)"
          + (if .ReadOnly == true then ",readonly" else "" end)
        ) |
        ("--mount", .)
      ),

      (
        if $skip_ports then empty
        else
          ($c.HostConfig.PortBindings // {}) | to_entries[] |
          .key as $container_port |
          (.value // [])[] |
          (
            (if .HostIp != null and .HostIp != "" then "\(.HostIp):" else "" end)
            + "\(.HostPort):\($container_port)"
          ) |
          ("-p", .)
        end
      ),

      (($c.HostConfig.CapAdd // [])[] | ("--cap-add", .)),
      (($c.HostConfig.CapDrop // [])[] | ("--cap-drop", .)),

      (
        ($c.HostConfig.Devices // [])[] |
        (
          "\(.PathOnHost):\(.PathInContainer)"
          + (if .CgroupPermissions != null and .CgroupPermissions != "" then ":\(.CgroupPermissions)" else "" end)
        ) |
        ("--device", .)
      ),

      (
        if $container_net then empty
        else
          (($c.HostConfig.Dns // [])[] | ("--dns", .)),
          (($c.HostConfig.ExtraHosts // [])[] | ("--add-host", .))
        end
      ),
      (($c.HostConfig.SecurityOpt // [])[] | ("--security-opt", .)),

      (
        ($c.HostConfig.Sysctls // {}) | to_entries[] |
        ("--sysctl", "\(.key)=\(.value)")
      ),

      (
        ($c.HostConfig.Ulimits // [])[] |
        (
          if .Hard == .Soft then "\(.Name)=\(.Soft)"
          else "\(.Name)=\(.Soft):\(.Hard)"
          end
        ) |
        ("--ulimit", .)
      ),

      (
        ($c.HostConfig.Tmpfs // {}) | to_entries[] |
        if (.value // "") == "" then ("--tmpfs", .key)
        else ("--tmpfs", "\(.key):\(.value)")
        end
      ),

      (if $c.HostConfig.Privileged == true then "--privileged" else empty end),
      (if $c.HostConfig.Init == true then "--init" else empty end),
      (if $c.HostConfig.ReadonlyRootfs == true then "--read-only" else empty end),
      (if ($c.HostConfig.Runtime // "") != "" then ("--runtime", $c.HostConfig.Runtime) else empty end),
      (if ($c.Config.User // "") != "" then ("--user", $c.Config.User) else empty end),
      (if ($c.Config.WorkingDir // "") != "" then ("--workdir", $c.Config.WorkingDir) else empty end),
      (
        if ($c.Config.Hostname // "") != "" and ($network != "host") and ($container_net | not) then
          ("--hostname", $c.Config.Hostname)
        else empty end
      ),
      (if ($c.HostConfig.ShmSize // 0) > 0 then ("--shm-size", ($c.HostConfig.ShmSize | tostring)) else empty end),
      (if ($c.HostConfig.Memory // 0) > 0 then ("--memory", ($c.HostConfig.Memory | tostring)) else empty end),
      (if ($c.HostConfig.NanoCpus // 0) > 0 then ("--cpus", (($c.HostConfig.NanoCpus / 1000000000) | tostring)) else empty end),
      (if ($c.HostConfig.PidMode // "") != "" then ("--pid", $c.HostConfig.PidMode) else empty end),
      (if ($c.HostConfig.IpcMode // "") != "" and $c.HostConfig.IpcMode != "private" then ("--ipc", $c.HostConfig.IpcMode) else empty end),
      (if ($c.HostConfig.UTSMode // "") != "" then ("--uts", $c.HostConfig.UTSMode) else empty end),
      (if ($c.HostConfig.CgroupnsMode // "") != "" then ("--cgroupns", $c.HostConfig.CgroupnsMode) else empty end),
      (if ($c.Config.StopSignal // "") != "" then ("--stop-signal", $c.Config.StopSignal) else empty end),
      (if ($c.Config.StopTimeout // null) != null then ("--stop-timeout", ($c.Config.StopTimeout | tostring)) else empty end),

      (
        ($c.HostConfig.RestartPolicy.Name // "") as $rn |
        if $rn == "" or $rn == "no" then empty
        elif ($c.HostConfig.RestartPolicy.MaximumRetryCount // 0) > 0 and $rn == "on-failure" then
          ("--restart", "\($rn):\($c.HostConfig.RestartPolicy.MaximumRetryCount)")
        else
          ("--restart", $rn)
        end
      ),

      (
        if ($c.HostConfig.LogConfig.Type // "") != "" then
          ("--log-driver", $c.HostConfig.LogConfig.Type),
          (($c.HostConfig.LogConfig.Config // {}) | to_entries[] | ("--log-opt", "\(.key)=\(.value)"))
        else empty end
      ),

      (
        ($c.Config.Healthcheck // null) as $h |
        if $h == null then empty
        else
          (
            ($h.Test // []) as $t |
            if ($t | length) == 0 or $t[0] == "NONE" then empty
            elif $t[0] == "CMD-SHELL" then ("--health-cmd", ($t[1:] | join(" ")))
            elif $t[0] == "CMD" then ("--health-cmd", ($t[1:] | join(" ")))
            else empty end
          ),
          (if ($h.Interval // 0) > 0 then ("--health-interval", "\(($h.Interval / 1000000000) | floor)s") else empty end),
          (if ($h.Timeout // 0) > 0 then ("--health-timeout", "\(($h.Timeout / 1000000000) | floor)s") else empty end),
          (if ($h.Retries // 0) > 0 then ("--health-retries", ($h.Retries | tostring)) else empty end),
          (if ($h.StartPeriod // 0) > 0 then ("--health-start-period", "\(($h.StartPeriod / 1000000000) | floor)s") else empty end)
        end
      ),

      (
        ($c.Config.Entrypoint // null) as $ep |
        if $ep == null then empty
        elif ($ep | type) == "string" then ("--entrypoint", $ep)
        elif ($ep | length) == 0 then ("--entrypoint", "")
        else ("--entrypoint", $ep[0]) end
      ),

      # Image last before command args
      $c.Config.Image,

      # Command: if entrypoint was an array with extra args, prepend them to Cmd
      (
        ($c.Config.Entrypoint // null) as $ep |
        ($c.Config.Cmd // []) as $cmd |
        if ($ep | type) == "array" and ($ep | length) > 1 then
          ($ep[1:] + $cmd)[]
        else
          $cmd[]
        end
      )
    ]
    | @sh
  ' "$inspect_file"
}

# Recreate a container from a saved inspect JSON file.
# Args: inspect_file, optional_server_names, optional_network_override
# Returns 0 on success. Logs via log() if available, else stderr.
recreate_container_from_inspect_file() {
  inspect_file="$1"
  new_server="${2:-}"
  network_override="${3:-}"

  name=$(jq -r '.[0].Name | ltrimstr("/")' "$inspect_file")
  if [ -z "$name" ] || [ "$name" = "null" ]; then
    if command -v log >/dev/null 2>&1; then
      log error "Cannot determine container name from inspect data"
    else
      echo "Cannot determine container name from inspect data" >&2
    fi
    return 1
  fi

  create_args=$(build_docker_create_args "$inspect_file" "$new_server" "$network_override") || return 1

  if command -v log >/dev/null 2>&1; then
    log debug "Recreating container $name via docker create"
  fi

  # shellcheck disable=SC2086
  eval "set -- $create_args"
  if ! create_output=$(docker create "$@" 2>&1); then
    echo "$create_output" >> "${DOCKER_LOG:-/dev/null}"
    if command -v log >/dev/null 2>&1; then
      log error "docker create failed for $name: $create_output"
    else
      echo "docker create failed for $name: $create_output" >&2
    fi
    return 1
  fi
  echo "$create_output" >> "${DOCKER_LOG:-/dev/null}"

  if ! start_output=$(docker start "$name" 2>&1); then
    echo "$start_output" >> "${DOCKER_LOG:-/dev/null}"
    if command -v log >/dev/null 2>&1; then
      log error "docker start failed for $name: $start_output"
    else
      echo "docker start failed for $name: $start_output" >&2
    fi
    return 1
  fi
  echo "$start_output" >> "${DOCKER_LOG:-/dev/null}"
  return 0
}

# List container names that use network_mode=container:<gluetun_id>
get_dependent_container_names() {
  gluetun_name="$1"
  gluetun_id=$(docker inspect --format='{{.Id}}' "$gluetun_name" 2>/dev/null || true)
  if [ -z "$gluetun_id" ]; then
    return 0
  fi

  docker ps -a --format '{{.Names}}' | while read -r container; do
    [ "$container" = "$gluetun_name" ] && continue
    network_mode=$(docker inspect --format='{{.HostConfig.NetworkMode}}' "$container" 2>/dev/null || true)
    case "$network_mode" in
      "container:$gluetun_id"|"container:$gluetun_name")
        printf '%s\n' "$container"
        ;;
    esac
  done
}
