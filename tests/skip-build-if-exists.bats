#!/usr/bin/env bats

load "${BATS_PLUGIN_PATH}/load.bash"
load '../lib/shared'

# export DOCKER_STUB_DEBUG=/dev/tty
# export BUILDKITE_AGENT_STUB_DEBUG=/dev/tty

setup_file() {
  export BUILDKITE_JOB_ID=1111
  export BUILDKITE_PIPELINE_SLUG=test
  export BUILDKITE_BUILD_NUMBER=1
}

teardown() {
  # some test failures may leave this file around
  rm -f docker-compose.buildkite*-override.yml
}

@test "Skip build and push when the image already exists" {
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_BUILD=myservice
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_PUSH=myservice:my.repository/myservice:abc123
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_SKIP_BUILD_IF_EXISTS=true

  stub docker \
    "manifest inspect my.repository/myservice:abc123 : echo '{}'"

  stub buildkite-agent \
    "meta-data set docker-compose-plugin-built-image-tag-myservice my.repository/myservice:abc123 : echo recorded \$4"

  run "$PWD"/hooks/command

  assert_success
  assert_output --partial "Image my.repository/myservice:abc123 already exists"
  assert_output --partial "All services already exist, skipping the build"
  assert_output --partial "Skipping push of my.repository/myservice:abc123"
  assert_output --partial "recorded my.repository/myservice:abc123"
  refute_output --partial "Building services"

  unstub docker
  unstub buildkite-agent
}

@test "Build and push when the image does not exist" {
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_BUILD=myservice
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_PUSH=myservice:my.repository/myservice:abc123
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_SKIP_BUILD_IF_EXISTS=true

  stub docker \
    "manifest inspect my.repository/myservice:abc123 : echo 'no such manifest: my.repository/myservice:abc123' >&2; exit 1" \
    "compose -f docker-compose.yml -p buildkite1111 build --pull myservice : echo built myservice" \
    "compose -f docker-compose.yml -p buildkite1111 config : echo ''" \
    "image inspect buildkite1111-myservice : exit 0" \
    "tag buildkite1111-myservice my.repository/myservice:abc123 : echo tagged image" \
    "push my.repository/myservice:abc123 : echo pushed myservice"

  stub buildkite-agent \
    "meta-data set docker-compose-plugin-built-image-tag-myservice my.repository/myservice:abc123 : echo recorded \$4"

  run "$PWD"/hooks/command

  assert_success
  assert_output --partial "Image my.repository/myservice:abc123 not found in the registry, building myservice"
  assert_output --partial "built myservice"
  assert_output --partial "pushed myservice"
  assert_output --partial "recorded my.repository/myservice:abc123"

  unstub docker
  unstub buildkite-agent
}

@test "Build when the registry answers manifest unknown" {
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_BUILD=myservice
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_PUSH=myservice:my.repository/myservice:abc123
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_SKIP_BUILD_IF_EXISTS=true

  stub docker \
    "manifest inspect my.repository/myservice:abc123 : echo 'manifest unknown: Requested image not found' >&2; exit 1" \
    "compose -f docker-compose.yml -p buildkite1111 build --pull myservice : echo built myservice" \
    "compose -f docker-compose.yml -p buildkite1111 config : echo ''" \
    "image inspect buildkite1111-myservice : exit 0" \
    "tag buildkite1111-myservice my.repository/myservice:abc123 : echo tagged image" \
    "push my.repository/myservice:abc123 : echo pushed myservice"

  stub buildkite-agent \
    "meta-data set docker-compose-plugin-built-image-tag-myservice my.repository/myservice:abc123 : echo recorded \$4"

  run "$PWD"/hooks/command

  assert_success
  assert_output --partial "not found in the registry, building myservice"
  refute_output --partial "Could not check"
  assert_output --partial "built myservice"

  unstub docker
  unstub buildkite-agent
}

@test "Build with a warning when the image can not be checked" {
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_BUILD=myservice
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_PUSH=myservice:my.repository/myservice:abc123
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_SKIP_BUILD_IF_EXISTS=true

  stub docker \
    "manifest inspect my.repository/myservice:abc123 : echo 'error getting credentials - err: exec: \"docker-credential-ecr-login\": executable file not found in \$PATH' >&2; exit 1" \
    "compose -f docker-compose.yml -p buildkite1111 build --pull myservice : echo built myservice" \
    "compose -f docker-compose.yml -p buildkite1111 config : echo ''" \
    "image inspect buildkite1111-myservice : exit 0" \
    "tag buildkite1111-myservice my.repository/myservice:abc123 : echo tagged image" \
    "push my.repository/myservice:abc123 : echo pushed myservice"

  stub buildkite-agent \
    "meta-data set docker-compose-plugin-built-image-tag-myservice my.repository/myservice:abc123 : echo recorded \$4"

  run "$PWD"/hooks/command

  assert_success
  assert_output --partial "Could not check whether my.repository/myservice:abc123 exists, building myservice"
  assert_output --partial "executable file not found"
  assert_output --partial "built myservice"
  assert_output --partial "pushed myservice"

  unstub docker
  unstub buildkite-agent
}

@test "Only build the services whose image does not exist" {
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_BUILD_0=myservice1
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_BUILD_1=myservice2
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_PUSH_0=myservice1:my.repository/myservice1:abc123
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_PUSH_1=myservice2:my.repository/myservice2:def456
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_SKIP_BUILD_IF_EXISTS=true

  stub docker \
    "manifest inspect my.repository/myservice1:abc123 : echo '{}'" \
    "manifest inspect my.repository/myservice2:def456 : echo 'no such manifest' >&2; exit 1" \
    "compose -f docker-compose.yml -p buildkite1111 build --pull myservice2 : echo built myservice2" \
    "compose -f docker-compose.yml -p buildkite1111 config : echo ''" \
    "image inspect buildkite1111-myservice2 : exit 0" \
    "tag buildkite1111-myservice2 my.repository/myservice2:def456 : echo tagged image" \
    "push my.repository/myservice2:def456 : echo pushed myservice2"

  stub buildkite-agent \
    "meta-data set docker-compose-plugin-built-image-tag-myservice1 my.repository/myservice1:abc123 : echo recorded \$4" \
    "meta-data set docker-compose-plugin-built-image-tag-myservice2 my.repository/myservice2:def456 : echo recorded \$4"

  run "$PWD"/hooks/command

  assert_success
  assert_output --partial "Building services myservice2"
  refute_output --partial "built myservice1"
  assert_output --partial "built myservice2"
  assert_output --partial "pushed myservice2"
  assert_output --partial "recorded my.repository/myservice1:abc123"
  assert_output --partial "recorded my.repository/myservice2:def456"

  unstub docker
  unstub buildkite-agent
}

@test "Build a service unless all its push targets exist" {
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_BUILD=myservice
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_PUSH_0=myservice:my.repository/myservice:abc123
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_PUSH_1=myservice:my.repository/myservice:latest
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_SKIP_BUILD_IF_EXISTS=true

  stub docker \
    "manifest inspect my.repository/myservice:abc123 : echo '{}'" \
    "manifest inspect my.repository/myservice:latest : echo 'no such manifest' >&2; exit 1" \
    "compose -f docker-compose.yml -p buildkite1111 build --pull myservice : echo built myservice" \
    "compose -f docker-compose.yml -p buildkite1111 config : echo ''" \
    "image inspect buildkite1111-myservice : exit 0" \
    "tag buildkite1111-myservice my.repository/myservice:abc123 : echo tagged image" \
    "push my.repository/myservice:abc123 : echo pushed abc123" \
    "compose -f docker-compose.yml -p buildkite1111 config : echo ''" \
    "image inspect buildkite1111-myservice : exit 0" \
    "tag buildkite1111-myservice my.repository/myservice:latest : echo tagged image" \
    "push my.repository/myservice:latest : echo pushed latest"

  stub buildkite-agent \
    "meta-data set docker-compose-plugin-built-image-tag-myservice my.repository/myservice:abc123 : echo recorded \$4" \
    "meta-data set docker-compose-plugin-built-image-tag-myservice my.repository/myservice:latest : echo recorded \$4"

  run "$PWD"/hooks/command

  assert_success
  assert_output --partial "built myservice"
  assert_output --partial "pushed abc123"
  assert_output --partial "pushed latest"

  unstub docker
  unstub buildkite-agent
}

@test "Build without checking when the push target has no tag" {
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_BUILD=myservice
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_PUSH=myservice:my.repository/myservice
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_SKIP_BUILD_IF_EXISTS=true

  stub docker \
    "compose -f docker-compose.yml -p buildkite1111 build --pull myservice : echo built myservice" \
    "compose -f docker-compose.yml -p buildkite1111 config : echo ''" \
    "image inspect buildkite1111-myservice : exit 0" \
    "tag buildkite1111-myservice my.repository/myservice : echo tagged image" \
    "push my.repository/myservice : echo pushed myservice"

  stub buildkite-agent \
    "meta-data set docker-compose-plugin-built-image-tag-myservice my.repository/myservice : echo recorded \$4"

  run "$PWD"/hooks/command

  assert_success
  assert_output --partial "Building myservice: 'my.repository/myservice' has no tag to check"
  assert_output --partial "built myservice"

  unstub docker
  unstub buildkite-agent
}

@test "Set build-alias metadata when the image already exists" {
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_BUILD=myservice
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_PUSH=myservice:my.repository/myservice:abc123
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_BUILD_ALIAS_0=myservice-1
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_BUILD_ALIAS_1=myservice-2
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_SKIP_BUILD_IF_EXISTS=true

  stub docker \
    "manifest inspect my.repository/myservice:abc123 : echo '{}'"

  stub buildkite-agent \
    "meta-data set docker-compose-plugin-built-image-tag-myservice \* : echo myservice:\$4" \
    "meta-data set docker-compose-plugin-built-image-tag-myservice-1 \* : echo myservice-1:\$4" \
    "meta-data set docker-compose-plugin-built-image-tag-myservice-2 \* : echo myservice-2:\$4"

  run "$PWD"/hooks/command

  assert_success
  assert_output --partial "myservice:my.repository/myservice:abc123"
  assert_output --partial "myservice-1:my.repository/myservice:abc123"
  assert_output --partial "myservice-2:my.repository/myservice:abc123"

  unstub docker
  unstub buildkite-agent
}

@test "Expand push vars before checking the image" {
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_BUILD=myservice
  # shellcheck disable=SC2016 # expanded by the plugin
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_PUSH='myservice:my.repository/myservice:${MY_TAG}'
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_EXPAND_PUSH_VARS=true
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_SKIP_BUILD_IF_EXISTS=true
  export MY_TAG=abc123

  stub docker \
    "manifest inspect my.repository/myservice:abc123 : echo '{}'"

  stub buildkite-agent \
    "meta-data set docker-compose-plugin-built-image-tag-myservice my.repository/myservice:abc123 : echo recorded \$4"

  run "$PWD"/hooks/command

  assert_success
  assert_output --partial "recorded my.repository/myservice:abc123"

  unstub docker
  unstub buildkite-agent
}

@test "Never check the registry when the option is off" {
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_BUILD=myservice
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_PUSH=myservice:my.repository/myservice:abc123

  stub docker \
    "compose -f docker-compose.yml -p buildkite1111 build --pull myservice : echo built myservice" \
    "compose -f docker-compose.yml -p buildkite1111 config : echo ''" \
    "image inspect buildkite1111-myservice : exit 0" \
    "tag buildkite1111-myservice my.repository/myservice:abc123 : echo tagged image" \
    "push my.repository/myservice:abc123 : echo pushed myservice"

  stub buildkite-agent \
    "meta-data set docker-compose-plugin-built-image-tag-myservice my.repository/myservice:abc123 : echo recorded \$4"

  run "$PWD"/hooks/command

  assert_success
  refute_output --partial "manifest inspect"
  assert_output --partial "built myservice"
  assert_output --partial "pushed myservice"

  unstub docker
  unstub buildkite-agent
}

@test "Skip bake when the image already exists" {
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_BUILD=myservice
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_BAKE=true
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_SKIP_BUILD_IF_EXISTS=true

  stub docker \
    "compose -f docker-compose.yml -p buildkite1111 config : printf '%s\n' '  myservice:' '    image: my.repository/myservice:abc123'" \
    "manifest inspect my.repository/myservice:abc123 : echo '{}'"

  stub buildkite-agent \
    "meta-data set docker-compose-plugin-built-image-tag-myservice my.repository/myservice:abc123 : echo recorded \$4"

  run "$PWD"/hooks/command

  assert_success
  assert_output --partial "All services already exist, skipping the build"
  assert_output --partial "recorded my.repository/myservice:abc123"
  refute_output --partial "Building and pushing services with bake"

  unstub docker
  unstub buildkite-agent
}

@test "Only bake the services whose image does not exist" {
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_BUILD_0=myservice1
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_BUILD_1=myservice2
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_BAKE=true
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_SKIP_BUILD_IF_EXISTS=true

  stub docker \
    "compose -f docker-compose.yml -p buildkite1111 config : printf '%s\n' '  myservice1:' '    image: my.repository/myservice1:abc123' '  myservice2:' '    image: my.repository/myservice2:def456'" \
    "manifest inspect my.repository/myservice1:abc123 : echo '{}'" \
    "manifest inspect my.repository/myservice2:def456 : echo 'manifest unknown' >&2; exit 1" \
    "buildx bake --file docker-compose.buildkite-1-bake-override.yml --pull --push myservice2 : echo baked myservice2"

  stub buildkite-agent \
    "meta-data set docker-compose-plugin-built-image-tag-myservice1 my.repository/myservice1:abc123 : echo recorded \$4" \
    "meta-data set docker-compose-plugin-built-image-tag-myservice2 my.repository/myservice2:def456 : echo recorded \$4"

  run "$PWD"/hooks/command

  assert_success
  assert_output --partial "baked myservice2"
  assert_output --partial "recorded my.repository/myservice1:abc123"
  assert_output --partial "recorded my.repository/myservice2:def456"

  unstub docker
  unstub buildkite-agent
}
