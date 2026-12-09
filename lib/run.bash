#!/bin/bash

# Removes the project's containers, networks and (unless leave-volumes) volumes
# within a total time budget. When the job is cancelled or times out, the agent
# SIGKILLs this hook once its cancel-signal-timeout (10s by default, counted from
# the cancel) runs out. That only kills the docker CLI; dockerd keeps the
# containers running. So the containers are force-removed first, with plain
# docker calls that don't need Compose, and the budget is kept short.
compose_cleanup() {
  local failures=0
  local budget

  if [[ "${BUILDKITE_JOB_CANCELLED:-false}" == "true" ]]; then
    budget="$(plugin_read_config CLEANUP_TIMEOUT_ON_CANCEL "")"
    if [[ -z "$budget" ]]; then
      # Half of the agent's cancel window, leaving the rest for the command
      # to stop and for other pre-exit hooks
      budget=$(( $(agent_cancel_signal_timeout) / 2 ))
      budget=$(( budget > 2 ? budget : 2 ))
    fi
    echo "Job was cancelled, limiting cleanup to ${budget}s" >&2
  else
    budget="${_CLEANUP_DEADLINE:-90}"
  fi

  local end=$((SECONDS + budget))
  local remove_volumes=true
  if [[ "$(plugin_read_config LEAVE_VOLUMES 'false')" != "false" ]]; then
    remove_volumes=false
  fi

  # Let containers handle SIGTERM, using up to half of the budget
  if [[ "$(plugin_read_config GRACEFUL_SHUTDOWN 'false')" != "false" ]]; then
    local stop_budget=$(( (end - SECONDS) / 2 ))
    if ! run_with_deadline "$(( stop_budget > 2 ? stop_budget : 2 ))" run_docker_compose stop; then
      failures=$((failures + 1))
    fi
  fi

  # Kill and remove the containers. This runs even when the budget is spent,
  # because leftover containers keep using the host's memory and CPU.
  local remaining=$((end - SECONDS))
  if ! run_with_deadline "$(( remaining > 2 ? remaining : 2 ))" remove_project_containers "$remove_volumes"; then
    failures=$((failures + 1))
  fi

  # Remove the networks, volumes and anything the step above missed
  local down_params=(down --remove-orphans --timeout 0)
  if [[ "$remove_volumes" == "true" ]]; then
    down_params+=(--volumes)
  fi

  remaining=$((end - SECONDS))
  if [[ "$remaining" -lt 2 ]]; then
    echo "+++ :warning: Out of cleanup time, skipping docker compose ${down_params[*]}" >&2
    failures=$((failures + 1))
  elif ! run_with_deadline "$remaining" run_docker_compose "${down_params[@]}"; then
    failures=$((failures + 1))
  fi

  return "${failures}"
}

# Prints the agent's cancel-signal-timeout in whole seconds. Agent v4 sets
# BUILDKITE_CANCEL_SIGNAL_TIMEOUT as a Go duration such as "10s" or "1m30s";
# agent v3 sets BUILDKITE_CANCEL_GRACE_PERIOD in seconds. Defaults to 10.
agent_cancel_signal_timeout() {
  local timeout="${BUILDKITE_CANCEL_SIGNAL_TIMEOUT:-}"

  if [[ "$timeout" =~ ^(([0-9]+)h)?(([0-9]+)m)?(([0-9]+)(\.[0-9]+)?s)?$ && -n "$timeout" ]]; then
    echo $(( 10#${BASH_REMATCH[2]:-0} * 3600 + 10#${BASH_REMATCH[4]:-0} * 60 + 10#${BASH_REMATCH[6]:-0} ))
  elif [[ "${BUILDKITE_CANCEL_GRACE_PERIOD:-}" =~ ^[0-9]+$ ]]; then
    echo "$BUILDKITE_CANCEL_GRACE_PERIOD"
  else
    echo 10
  fi
}

# Force-removes all of the project's containers, running or not
remove_project_containers() {
  local remove_volumes="$1"
  local ids

  ids="$(docker_ps_by_project -q)" || return 1
  if [[ -z "$ids" ]]; then
    return 0
  fi

  local rm_params=(rm --force)
  if [[ "$remove_volumes" == "true" ]]; then
    rm_params+=(--volumes)
  fi

  # shellcheck disable=SC2086 # split the newline-separated IDs
  plugin_prompt_and_run docker "${rm_params[@]}" $ids >/dev/null
}

# Checks for failed containers and writes logs for them the the provided dir
check_linked_containers_and_save_logs() {
  local service="$1"
  local logdir="$2"
  local uploadlogs="$3"
  local uploadall="false"

  if [[ "$uploadlogs" =~ ^(false|off|0|never)$ ]]; then
    # Skip all if we are not uploading logs
    return
  elif [[ "$uploadlogs" =~ ^(true|on|1|always)$ ]]; then
    uploadall="true"
  fi

  [[ -d "$logdir" ]] && rm -rf "$logdir"
  mkdir -p "$logdir"

  # Get list of container if to service labels
  containers=()
  while IFS=$'\n' read -r container ; do
    [[ -n "$container" ]] && containers+=("$container")
  done < <(docker_ps_by_project --format '{{.ID}}\t{{.Label "com.docker.compose.service"}}')

  # Iterate over containers, handling empty container array as a possibility
  for line in "${containers[@]+"${containers[@]}"}" ; do
    # Split tab-delimited tokens into service name and container id
    service_name="$(cut -d$'\t' -f2 <<<"$line")"
    service_container_id="$(cut -d$'\t' -f1 <<<"$line")"

    # Skip uploading logs for the primary service container
    if [[ "$service_name" == "$service" ]] ; then
      continue
    fi

    service_exit_code="$(docker inspect --format='{{.State.ExitCode}}' "$service_container_id")"

    # Capture logs if the linked container failed
    if [[ "$service_exit_code" -ne 0 ]] ; then
      echo "+++ :warning: Linked service $service_name exited with $service_exit_code"
      plugin_prompt_and_run docker logs --timestamps --tail 5 "$service_container_id"
      docker logs -t "$service_container_id" &>"${logdir}/${service_name}.log"
    elif $uploadall; then
      docker logs -t "$service_container_id" &>"${logdir}/${service_name}.log"
    fi
  done
}

# docker-compose's -v arguments don't do local path expansion like the .yml
# versions do. So we add very simple support for the common and basic case.
#
# "./foo:/foo" => "/buildkite/builds/.../foo:/foo"
expand_relative_volume_path() {
  local path

  if [[ "$(plugin_read_config EXPAND_VOLUME_VARS 'false')" == "true" ]]; then
    path=$(eval echo "$1")
  else
    path="$1"
  fi

  local pwd="$PWD"

  # docker-compose's -v expects native paths on windows, so convert back.
  #
  # "/c/Users/..." => "C:\Users\..."
  if is_windows ; then
    pwd="$(cygpath -w "$PWD")"
  fi



  echo "${path/.\//$pwd/}"
}

# Prints information about the failed containers.
function print_failed_container_information() {
  # Get list of failed containers
  containers=()
  while read -r container ; do
    [[ -n "$container" ]] && containers+=("$container")
  done <<< "$(docker_ps_by_project -q)"

  failed_containers=()
  if [[ 0 != "${#containers[@]}" ]] ; then
    while read -r container ; do
      [[ -n "$container" ]] && failed_containers+=("$container")
    done <<< "$(docker inspect -f '{{if ne 0 .State.ExitCode}}{{.Name}}.{{.State.ExitCode}}{{ end }}' \
      "${containers[@]}")"
  fi

  if [[ 0 != "${#failed_containers[@]}" ]] ; then
    echo "+++ :warning: Some containers had non-zero exit codes"
    docker_ps_by_project \
      --format 'table {{.Label "com.docker.compose.service"}}\t{{ .ID }}\t{{ .Status }}'
  fi
}

# Uploads the container's logs, respecting the `UPLOAD_CONTAINER_LOGS` option
function upload_container_logs() {
  run_service="$1"

  if [[ -n "${BUILDKITE_AGENT_ACCESS_TOKEN:-}" ]] ; then
    check_linked_containers_and_save_logs \
      "$run_service" "docker-compose-logs" \
      "$(plugin_read_config UPLOAD_CONTAINER_LOGS "on-error")"

    if [[ -d "docker-compose-logs" ]] && test -n "$(find docker-compose-logs/ -maxdepth 1 -name '*.log' -print)"; then
      echo "~~~ Uploading linked container logs"
      buildkite-agent artifact upload "docker-compose-logs/*.log"
    fi
  fi
}

# Prints the names of the env vars the buildkite-agent CLI needs to reach the
# right Agent API: the endpoint, and the request headers (such as the shard ID)
# that the agent exports as BUILDKITE_REQUEST_HEADER_<NAME>. Header names come
# from the server, so match the prefix instead of listing names.
agent_api_env_vars() {
  if [[ -n "${BUILDKITE_AGENT_ENDPOINT:-}" ]] ; then
    echo "BUILDKITE_AGENT_ENDPOINT"
  fi
  compgen -e BUILDKITE_REQUEST_HEADER_ || true
}
