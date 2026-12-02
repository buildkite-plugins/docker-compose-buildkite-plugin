#!/bin/bash

# Prints the `image` of the given service from the resolved Compose config.
# An already-resolved config (the output of `docker compose config`) can be
# passed as the second argument to avoid re-running it for every service.
compose_image_for_service() {
  local service="$1"
  local compose_config="${2:-}"
  local image=""

  if [[ -z "$compose_config" ]] ; then
    compose_config=$(run_docker_compose config)
  fi

  image=$(printf '%s\n' "$compose_config" \
    | grep -E "^(  [._[:alnum:]-]+:|    image:)" \
    | grep -E "(  ${service}:)" -A 1 \
    | grep -oE '  image: (.+)' \
    | awk '{print $2}')

  echo "$image"
}

default_compose_image_for_service() {
  local service="$1"
  
  local separator="-"
  if [[ "$(plugin_read_config CLI_VERSION "2")" == "1" ]] || [[ "$(plugin_read_config COMPATIBILITY "false")" == "true" ]] ; then
    separator="_"
  fi

  printf '%s%s%s\n' "$(docker_compose_project_name)" "$separator" "$service"
}

docker_image_exists() {
  local image="$1"
  plugin_prompt_and_run docker image inspect "${image}" &> /dev/null
}

# Expands the variables in a push entry when expand-push-vars is enabled
expand_push_target() {
  if [[ "$(plugin_read_config EXPAND_PUSH_VARS 'false')" == "true" ]]; then
    eval echo "$1"
  else
    echo "$1"
  fi
}

# Used by skip-build-if-exists: succeeds only if every given image of the
# service is already in its registry. An image without a tag, or one that can't
# be checked, means the service is built as usual. docker manifest inspect also
# answers "no such manifest" when the registry refuses access, so that case
# can't be told apart from a missing image.
images_already_pushed() {
  local service="$1"
  shift
  local image output

  if [[ $# -eq 0 ]]; then
    echo "~~~ :docker: Building ${service}: there is no image to check"
    return 1
  fi

  for image in "$@"; do
    if [[ -z "${image}" ]] || [[ "${image##*/}" != *:* ]]; then
      echo "~~~ :docker: Building ${service}: '${image:-${service}}' has no tag to check"
      return 1
    fi

    plugin_prompt docker manifest inspect "${image}"
    if output="$(docker manifest inspect "${image}" 2>&1 >/dev/null)"; then
      echo "~~~ :docker: Image ${image} already exists"
      continue
    fi

    if grep -qiE 'no such manifest|manifest unknown' <<< "${output}"; then
      echo "~~~ :docker: Image ${image} not found in the registry, building ${service}"
    else
      echo "+++ :warning: Could not check whether ${image} exists, building ${service}"
      echo "${output}"
    fi
    return 1
  done
}
