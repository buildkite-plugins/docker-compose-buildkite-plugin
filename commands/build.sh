#!/bin/bash
set -ueo pipefail

override_file="docker-compose.buildkite-${BUILDKITE_BUILD_NUMBER}-override.yml"
build_images=()
build_params=()

if [[ "${BUILDKITE_PLUGIN_DOCKER_COMPOSE_COLLAPSE_LOGS:-false}" = "true" ]]; then
  group_type="---"
else
  group_type="+++"
fi

if [[ "$(plugin_read_config BUILDKIT "true")" == "true" ]]; then
  export DOCKER_BUILDKIT=1
  export COMPOSE_DOCKER_CLI_BUILD=1
  export BUILDKIT_PROGRESS=plain
fi

get_caches_for_service() {
  local service="$1"

  # Read any cache-from parameters provided
  # If no-cache is set skip pulling the cache-from images
  if [[ "$(plugin_read_config NO_CACHE "false")" == "false" ]] ; then
    for line in $(plugin_read_list CACHE_FROM) ; do
      IFS=':' read -r -a tokens <<< "$line"
      service_name=${tokens[0]}
      service_image=$(IFS=':'; echo "${tokens[*]:1}")

      if [ "${service_name}" == "${service}" ]; then
        if [[ -n "${cache_branch_suffix}" ]] ; then
          branch_cache "$service_image" || true
        fi
        echo "$service_image"
      fi
    done
  fi
}

get_caches_to_service() {
  local service="$1"

  # If cache-to is disabled for this branch skip exporting the caches
  if [[ "${cache_to_enabled}" != "true" ]] ; then
    return
  fi

  # Read any cache-to parameters provided
  for line in $(plugin_read_list CACHE_TO) ; do
    IFS=':' read -r -a tokens <<< "$line"
    service_name=${tokens[0]}
    service_image=$(IFS=':'; echo "${tokens[*]:1}")

    if [ "${service_name}" == "${service}" ]; then
      if [[ -z "${cache_branch_suffix}" ]] ; then
        echo "$service_image"
      elif ! branch_cache "$service_image" ; then
        echo "Skipping cache-to '${service_image}': cache-per-branch only exports type=registry caches with a tagged ref" >&2
      fi
    fi
  done
}

# Points a registry cache at the branch's own tag, e.g. ref=registry/app:cache
# becomes ref=registry/app:cache-feature-x-53981c21. Fails for other caches,
# including digest refs (registry/app@sha256:...), which have no tag to extend.
branch_cache() {
  local cache="$1" ref tag
  ref="${cache#*ref=}"
  ref="${ref%%,*}"
  [[ "${cache}" == *"type=registry"* ]] && [[ "${ref}" != *@* ]] && [[ "${ref##*/}" == *:* ]] || return 1
  tag="${ref##*:}"
  # Shorten the original tag rather than the suffix to stay within Docker's 128-character limit
  tag="${tag:0:$((128 - ${#cache_branch_suffix}))}${cache_branch_suffix}"
  echo "${cache/"ref=${ref}"/"ref=${ref%:*}:${tag}"}"
}

# With cache-to-default-branch-only, only builds of the pipeline's default
# branch export caches, so other branches can read them but never overwrite them
# (cache-per-branch takes precedence, as it never writes the default-branch cache either)
cache_to_enabled="true"
if [[ "$(plugin_read_config CACHE_TO_DEFAULT_BRANCH_ONLY "false")" == "true" ]] && \
  [[ "$(plugin_read_config CACHE_PER_BRANCH "false")" != "true" ]] && \
  { [[ -z "${BUILDKITE_PIPELINE_DEFAULT_BRANCH:-}" ]] || [[ "${BUILDKITE_BRANCH:-}" != "${BUILDKITE_PIPELINE_DEFAULT_BRANCH}" ]]; } ; then
  cache_to_enabled="false"
  echo "Skipping cache-to: branch '${BUILDKITE_BRANCH:-}' is not the default branch '${BUILDKITE_PIPELINE_DEFAULT_BRANCH:-}'"
fi

# With cache-per-branch, builds of other branches read both their own cache and the
# default-branch one and write only their own, so they never overwrite it
cache_branch_suffix=""
if [[ "$(plugin_read_config CACHE_PER_BRANCH "false")" == "true" ]] && \
  { [[ -z "${BUILDKITE_PIPELINE_DEFAULT_BRANCH:-}" ]] || [[ "${BUILDKITE_BRANCH:-}" != "${BUILDKITE_PIPELINE_DEFAULT_BRANCH}" ]]; } ; then
  # The hash keeps branches apart whose names sanitize or shorten to the same value
  read -r cache_branch_hash _ < <(printf '%s' "${BUILDKITE_BRANCH:-}" | cksum)
  cache_branch_name="${BUILDKITE_BRANCH//[^A-Za-z0-9_.-]/-}"
  cache_branch_suffix="$(printf -- '-%.40s-%08x' "${cache_branch_name}" "${cache_branch_hash}")"
  echo "Using per-branch caches with tag suffix '${cache_branch_suffix}'"
fi

# With skip-build-if-exists, services whose push targets are all in the registry
# already are neither built nor pushed (bake checks the images it would push itself)
skipped_services=()
if [[ "$(plugin_read_config SKIP_BUILD_IF_EXISTS "false")" == "true" ]] && \
  [[ "$(plugin_read_config BAKE "false")" != "true" ]] ; then
  for service_name in $(plugin_read_list BUILD) ; do
    push_images=()
    for line in $(plugin_read_list PUSH) ; do
      push_target="$(expand_push_target "$line")"
      if [[ "${push_target%%:*}" == "${service_name}" ]] ; then
        push_image="${push_target#"${service_name}"}"
        push_images+=("${push_image#:}")
      fi
    done

    if images_already_pushed "${service_name}" ${push_images[@]+"${push_images[@]}"} ; then
      skipped_services+=("${service_name}")
    fi
  done
fi

# Run through all images in the build property, either a single item or a list
# and build up a list of service name, image name and optional cache-froms and cache-tos to
# write into a docker-compose override file
for service_name in $(plugin_read_list BUILD) ; do
  if in_array "${service_name}" "${skipped_services[@]+"${skipped_services[@]}"}" ; then
    continue
  fi

  target="$(plugin_read_config TARGET "")"
  image_name="" # no longer used here

  cache_from=()
  for cache_line in $(get_caches_for_service "$service_name"); do
    cache_from+=("$cache_line")
  done

  cache_to=()
  for cache_line in $(get_caches_to_service "$service_name"); do
    cache_to+=("$cache_line")
  done

  labels=()
  while read -r label ; do
    [[ -n "${label:-}" ]] && labels+=("${label}")
  done <<< "$(plugin_read_list BUILD_LABELS)"

  if [[ -n "${target}" ]] || [[ "${#labels[@]}" -gt 0 ]] || [[ "${#cache_to[@]}" -gt 0 ]] || [[ "${#cache_from[@]}" -gt 0 ]]; then
    build_images+=("$service_name" "${image_name}" "${target}")

    build_images+=("${#cache_from[@]}")
    if [[ "${#cache_from[@]}" -gt 0 ]]; then
      build_images+=("${cache_from[@]}")
    fi

    build_images+=("${#cache_to[@]}")
    if [[ "${#cache_to[@]}" -gt 0 ]]; then
      build_images+=("${cache_to[@]}")
    fi

    build_images+=("${#labels[@]}")
    if [[ "${#labels[@]}" -gt 0 ]]; then
      build_images+=("${labels[@]}")
    fi
  fi
done

if [[ ${#build_images[@]} -gt 0 ]] ; then
  echo "~~~ :docker: Creating a modified docker-compose config"
  build_image_override_file "${build_images[@]}" | tee "$override_file"
fi

services=()

# Parse the list of services to build into an array
while read -r line ; do
  [[ -n "$line" ]] || continue
  if in_array "$line" "${skipped_services[@]+"${skipped_services[@]}"}" ; then
    continue
  fi
  services+=("$line")
done <<< "$(plugin_read_list BUILD)"

if [[ ${#services[@]} -eq 0 ]] ; then
  echo "~~~ :docker: All services already exist, skipping the build"
  return 0
fi

# When `bake` is enabled, build (and push) with `docker buildx bake` instead of
# `docker compose build`, which avoids loading the image into the local daemon.
if [[ "$(plugin_read_config BAKE "false")" == "true" ]] ; then
  # `docker buildx bake` has no equivalent of `--with-dependencies`: it only
  # builds the targets it is given. Fail loudly rather than silently skipping.
  if [[ "$(plugin_read_config WITH_DEPENDENCIES "false")" == "true" ]] ; then
    echo "🚨 The with-dependencies option is not supported together with bake; list the dependencies in the build option instead"
    exit 1
  fi

  # bake pushes the image itself and, with the docker-container/remote drivers,
  # never loads it into the daemon, so a `push` in the same step would fail to
  # find it (and is redundant anyway).
  if [[ -n "$(plugin_read_list PUSH)" ]] ; then
    echo "🚨 The push option can not be combined with bake in the same step, as bake already pushes the built image"
    exit 1
  fi

  build_with_bake "${override_file}" "${group_type}" "${services[@]}"
  return 0
fi

if [[ -f "${override_file}" ]]; then
  build_params+=(-f "${override_file}")
fi

build_params+=(build)

if [[ ! "$(plugin_read_config SKIP_PULL "false")" == "true" ]] ; then
  build_params+=(--pull)
fi

if [[ -n "$(plugin_read_config BUILDER_NAME "")" ]] && [[ "$(plugin_read_config BUILDER_USE "false")" == "true" ]]; then
  build_params+=("--builder" "$(plugin_read_config BUILDER_NAME "")")
fi

if [[ "$(plugin_read_config NO_CACHE "false")" == "true" ]] ; then
  build_params+=(--no-cache)
fi

if [[ "$(plugin_read_config BUILD_PARALLEL "false")" == "true" ]] ; then
  build_params+=(--parallel)
fi

if [[ "$(plugin_read_config BUILDKIT_INLINE_CACHE "false")" == "true" ]] ; then
  build_params+=("--build-arg" "BUILDKIT_INLINE_CACHE=1")
fi

if [[ "$(plugin_read_config WITH_DEPENDENCIES "false")" == "true" ]] ; then
  build_params+=(--with-dependencies)
fi

if [[ "$(plugin_read_config SSH "false")" != "false" ]] ; then
  if [[ "${DOCKER_BUILDKIT:-}" != "1" && "${BUILDKITE_PLUGIN_DOCKER_COMPOSE_CLI_VERSION:-2}" != "2" ]]; then
    echo "🚨 You can not use the ssh option if you are not using buildkit"
    exit 1
  fi

  SSH_CONTEXT="$(plugin_read_config SSH)"
  if [[ "${SSH_CONTEXT}" == "true" ]]; then
    # ssh option was a boolean
    SSH_CONTEXT='default'
  fi
  build_params+=(--ssh "${SSH_CONTEXT}")
fi

while read -r arg ; do
  [[ -n "${arg:-}" ]] && build_params+=("--build-arg" "${arg}")
done <<< "$(plugin_read_list ARGS)"

echo "${group_type} :docker: Building services ${services[*]}"
run_docker_compose "${build_params[@]}" "${services[@]}"
