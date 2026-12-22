#!/usr/bin/env bats

load "${BATS_PLUGIN_PATH}/load.bash"
load '../lib/shared'
load '../lib/run'

setup () {
  export HIDE_PROMPT=1
  run_docker_compose() {
    # shellcheck disable=2317 # funtion used by loaded scripts
    stubbed_run_docker_compose "$@"
  }
}

@test "run_with_deadline allows a fast command to complete" {
  run run_with_deadline 5 echo "done"
  assert_success
  assert_output "done"
}

@test "run_with_deadline terminates a hanging command within the deadline" {
  local start=$SECONDS
  run run_with_deadline 2 sleep 100
  assert_failure
  [[ $((SECONDS - start)) -lt 5 ]]
}

@test "run_with_deadline kills descendant processes after the deadline" {
  run run_with_deadline 1 bash -c 'sleep 9999 & wait'
  assert_failure
  ! pgrep -f "sleep 9999" >/dev/null 2>&1
}

@test "run_with_deadline kills TERM-resistant processes via SIGKILL escalation" {
  local start=$SECONDS
  # bash ignores SIGTERM; only SIGKILL from the escalation path can stop it
  run run_with_deadline 2 bash -c 'trap "" TERM; while true; do sleep 9998; done'
  assert_failure
  [[ $((SECONDS - start)) -lt 6 ]]
  ! pgrep -f "sleep 9998" >/dev/null 2>&1
}
@test "run_with_deadline includes escalation in the deadline" {
     local sleep_calls="${BATS_TEST_TMPDIR}/sleep-calls"

     sleep() {
       printf '%s\n' "$1" >> "$sleep_calls"
     }

     run run_with_deadline 5 bash -c 'trap "" TERM; while :; do :; done'
     assert_failure

     run cat "$sleep_calls"
     assert_success
     assert_output $'4\n1'
   }
@test "Default cleanup of docker-compose" {
  stub docker \
    "ps -a --filter label=com.docker.compose.project=buildkite -q : printf 'abc\\ndef\\n'" \
    "rm --force --volumes abc def : echo docker \$@ >&2"
  stub stubbed_run_docker_compose \
    "down --remove-orphans --timeout 0 --volumes : echo compose \$@"

  run compose_cleanup

  assert_success
  assert_equal "${lines[0]}" "docker rm --force --volumes abc def"
  assert_equal "${lines[1]}" "compose down --remove-orphans --timeout 0 --volumes"

  unstub docker
  unstub stubbed_run_docker_compose
}

@test "Cleanup skips container removal when the project has no containers" {
  stub docker \
    "ps -a --filter label=com.docker.compose.project=buildkite -q : true"
  stub stubbed_run_docker_compose \
    "down --remove-orphans --timeout 0 --volumes : echo compose \$@"

  run compose_cleanup

  assert_success
  assert_output "compose down --remove-orphans --timeout 0 --volumes"

  unstub docker
  unstub stubbed_run_docker_compose
}

@test "Possible to gracefully shutdown containers in docker-compose cleanup" {
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_GRACEFUL_SHUTDOWN=1
  stub docker \
    "ps -a --filter label=com.docker.compose.project=buildkite -q : echo abc" \
    "rm --force --volumes abc : echo docker \$@ >&2"
  stub stubbed_run_docker_compose \
    "stop : echo compose \$@" \
    "down --remove-orphans --timeout 0 --volumes : echo compose \$@"

  run compose_cleanup

  assert_success
  assert_equal "${lines[0]}" "compose stop"
  assert_equal "${lines[1]}" "docker rm --force --volumes abc"
  assert_equal "${lines[2]}" "compose down --remove-orphans --timeout 0 --volumes"

  unstub docker
  unstub stubbed_run_docker_compose
}

@test "Possible to skip volume destruction in docker-compose cleanup" {
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_LEAVE_VOLUMES=1
  stub docker \
    "ps -a --filter label=com.docker.compose.project=buildkite -q : echo abc" \
    "rm --force abc : echo docker \$@ >&2"
  stub stubbed_run_docker_compose \
    "down --remove-orphans --timeout 0 : echo compose \$@"

  run compose_cleanup

  assert_success
  assert_equal "${lines[0]}" "docker rm --force abc"
  assert_equal "${lines[1]}" "compose down --remove-orphans --timeout 0"

  unstub docker
  unstub stubbed_run_docker_compose
}

@test "cleanup still runs down when listing containers fails" {
  stub docker \
    "ps -a --filter label=com.docker.compose.project=buildkite -q : exit 1"
  stub stubbed_run_docker_compose \
    "down --remove-orphans --timeout 0 --volumes : echo compose \$@"

  run compose_cleanup

  assert_failure 1
  assert_output "compose down --remove-orphans --timeout 0 --volumes"

  unstub docker
  unstub stubbed_run_docker_compose
}

@test "cleanup returns failure on rm failure" {
  stub docker \
    "ps -a --filter label=com.docker.compose.project=buildkite -q : echo abc" \
    "rm --force --volumes abc : exit 1"
  stub stubbed_run_docker_compose \
    "down --remove-orphans --timeout 0 --volumes : echo compose \$@"

  run compose_cleanup

  assert_failure 1
  assert_output "compose down --remove-orphans --timeout 0 --volumes"

  unstub docker
  unstub stubbed_run_docker_compose
}

@test "cleanup returns failure on down failure" {
  stub docker \
    "ps -a --filter label=com.docker.compose.project=buildkite -q : echo abc" \
    "rm --force --volumes abc : echo docker \$@ >&2"
  stub stubbed_run_docker_compose \
    "down --remove-orphans --timeout 0 --volumes : exit 1"

  run compose_cleanup

  assert_failure 1
  assert_output "docker rm --force --volumes abc"

  unstub docker
  unstub stubbed_run_docker_compose
}

@test "cleanup returns 2 failures on graceful stop and down failure" {
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_GRACEFUL_SHUTDOWN=1
  stub docker \
    "ps -a --filter label=com.docker.compose.project=buildkite -q : echo abc" \
    "rm --force --volumes abc : echo docker \$@ >&2"
  stub stubbed_run_docker_compose \
    "stop : exit 1" \
    "down --remove-orphans --timeout 0 --volumes : exit 1"

  run compose_cleanup

  assert_failure 2
  assert_output "docker rm --force --volumes abc"

  unstub docker
  unstub stubbed_run_docker_compose
}

@test "cancelled job cleanup stops within cleanup-timeout-on-cancel" {
  export BUILDKITE_JOB_CANCELLED=true
  export BUILDKITE_PLUGIN_DOCKER_COMPOSE_CLEANUP_TIMEOUT_ON_CANCEL=3
  # a slow dockerd: removing the containers takes longer than the whole budget
  stub docker \
    "ps -a --filter label=com.docker.compose.project=buildkite -q : echo abc" \
    "rm --force --volumes abc : sleep 9997"

  local start=$SECONDS
  run compose_cleanup

  assert_failure 2
  [[ $((SECONDS - start)) -lt 5 ]]
  assert_output --partial "limiting cleanup to 3s"
  assert_output --partial "Out of cleanup time, skipping docker compose down"
  ! pgrep -f "sleep 9997" >/dev/null 2>&1

  # the killed rm stub can't record its call, so only remove the stub
  unstub docker || true
}

@test "cancelled job cleanup removes containers before down within the budget" {
  export BUILDKITE_JOB_CANCELLED=true
  stub docker \
    "ps -a --filter label=com.docker.compose.project=buildkite -q : echo abc" \
    "rm --force --volumes abc : echo docker \$@ >&2"
  stub stubbed_run_docker_compose \
    "down --remove-orphans --timeout 0 --volumes : echo compose \$@"

  run compose_cleanup

  assert_success
  assert_line --index 0 "Job was cancelled, limiting cleanup to 5s"
  assert_line --index 1 "docker rm --force --volumes abc"
  assert_line --index 2 "compose down --remove-orphans --timeout 0 --volumes"

  unstub docker
  unstub stubbed_run_docker_compose
}

@test "cancelled job cleanup budget defaults to half the agent's cancel-signal-timeout" {
  export BUILDKITE_JOB_CANCELLED=true
  stub docker \
    "ps -a --filter label=com.docker.compose.project=buildkite -q : true" \
    "ps -a --filter label=com.docker.compose.project=buildkite -q : true" \
    "ps -a --filter label=com.docker.compose.project=buildkite -q : true"
  stub stubbed_run_docker_compose \
    "down --remove-orphans --timeout 0 --volumes : true" \
    "down --remove-orphans --timeout 0 --volumes : true" \
    "down --remove-orphans --timeout 0 --volumes : true"

  # agent v4 duration, which takes precedence over the v3 setting
  export BUILDKITE_CANCEL_SIGNAL_TIMEOUT=1m30s BUILDKITE_CANCEL_GRACE_PERIOD=40
  run compose_cleanup
  assert_success
  assert_output "Job was cancelled, limiting cleanup to 45s"

  # agent v3 seconds
  unset BUILDKITE_CANCEL_SIGNAL_TIMEOUT
  run compose_cleanup
  assert_output "Job was cancelled, limiting cleanup to 20s"

  # never below 2 seconds
  export BUILDKITE_CANCEL_SIGNAL_TIMEOUT=3s
  run compose_cleanup
  assert_output "Job was cancelled, limiting cleanup to 2s"

  unstub docker
  unstub stubbed_run_docker_compose
}
