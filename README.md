# Docker Compose Buildkite Plugin [![Build status](https://badge.buildkite.com/a1d1805d117ec32791cb22055aedc5ff709f1498024295bef0.svg?branch=master)](https://buildkite.com/buildkite/plugins-docker-compose)

A [Buildkite plugin](https://buildkite.com/docs/agent/v3/plugins) that lets you build, run and push build steps using [Docker Compose](https://docs.docker.com/compose/).

- Containers are built, run and linked on demand using Docker Compose
- Containers are namespaced to each build job, and cleaned up after use
- Supports pre-building of images, allowing for fast parallel builds across distributed agents
- Supports pushing tagged images to a repository

## Examples

You can learn a lot about how this plugin is used by browsing the [documentation examples](docs/examples.md).

## Configuration

Important: this plugin assumes that your Docker Compose file is named `docker-compose.yml`. If your file is named differently, make sure to set the plugin's `config` option or - more generally - set the pipeline-level environment variable `COMPOSE_FILE` with the right value. This is due to the possible usage of custom-named override files in some situations and can not be worked around due to limitations of Docker's `-f` option.

### Main Commands

You will need to specify at least one of the following to use this extension.

#### `build`

The name of a service to build and store, allowing following pipeline steps to run faster as they won't need to build the image. Either a single service or multiple services can be provided as an array.

If you do not specify a `push` option for the same services, the built image(s) will not be available to be used and may cause further steps to fail. If there is no `run` option, the step's `command` will be ignored.

#### `run`

The name of the service the command should be run within. If the docker-compose command would usually be `docker-compose run app test.sh` then the value would be `app`.

#### `push`

A list of services to push. You can specify just the service name to push or the format `service:registry:tag` to override where the service's image is pushed to. Needless to say, the image for the service must have been built in the very same step or built and pushed previously to ensure it is available for pushing.

**Important**: when the image for a service is pushed it sets metadata on the build so that future steps will know to use that image to run that service. This can lead to race conditions when pushing multiple images for a service. Can be turned off with the `push-metadata` option.

:warning: If a service does not have an `image` configuration and no registry/tag are specified in the `push` option, pushing of the service will be skipped by Docker.

:warning: The `push` command will fail when the image refers to a remote registry that requires a login and the agent has not been authenticated for it (for example, using the [ecr](https://github.com/buildkite-plugins/ecr-buildkite-plugin) or [docker-login](https://github.com/buildkite-plugins/docker-login-buildkite-plugin) plugins).

### Other options

None of the following are mandatory.

#### `pull` (run only, string or array)

Pull down multiple pre-built images. By default only the service that is being run will be pulled down, but this allows multiple images to be specified to handle prebuilt dependent images. Note that pulling will be skipped if the `skip-pull` option is activated.

#### `run-image` (run only, string)

Set the service image to pull during a run. This can be useful if the image was created outside of the plugin.

#### `collapse-logs` (boolean)

Whether to collapse or expand the log group that is created for the output of the main commands (`run`, `build` and `push`). When this setting is `true`, the output is collected into a `---` group, when `false` the output is collected into a `+++` group. Setting this to `true` can be useful to de-emphasize plugin output if your command creates its own `+++` group.

For more information see [Managing log output](https://buildkite.com/docs/pipelines/managing-log-output).

Default `false`

#### `config`

The file name of the Docker Compose configuration file to use. Can also be a list of filenames. If `$COMPOSE_FILE` is set, it will be used if `config` is not specified.

Default: `docker-compose.yml`

#### `build-alias` (push only, string or array)

Other docker-compose services that should be aliased to the service that was built. This is to have a pre-built image set for different services based off a single definition.

Important: this only works when building a single service, an error will be generated otherwise.

#### `args` (build only, string or array)

A list of KEY=VALUE that are passed through as build arguments when image is being built.

#### `env` or `environment` (run only, string, array, or map)

Environment variables to pass through to the container. Accepts a list of `KEY` or `KEY=VALUE` strings, or a map of `KEY: VALUE` pairs — matching the format used at the pipeline and step level in Buildkite.

List format:
```yaml
env:
  - MY_VAR=value
  - ANOTHER_VAR
```

Map format:
```yaml
env:
  MY_VAR: value
  ANOTHER_VAR: other
```

Only the list format supports bare keys (e.g. `- ANOTHER_VAR`) that inherit their value from the agent environment; map format requires an explicit value for each key.

When using map format, keys containing consecutive underscores may also set a collapsed-underscore alias on the agent, and both forms can be passed to the container. Prefer list format for keys with consecutive underscores.

Environment variables can also be applied to every container the agent runs, without editing any pipeline, via the `BUILDKITE_DOCKER_DEFAULT_ENVIRONMENT` agent environment variable. See [Agent-level defaults](#agent-level-defaults).

#### `env-propagation-list` (run only)

If you set this to `VALUE`, and `VALUE` is an environment variable containing a space-separated list of environment variables such as `A B C D`, then A, B, C, and D will all be propagated to the container. This is helpful when you've set up an `environment` hook to export secrets as environment variables, and you'd also like to programmatically ensure that secrets get propagated to containers, instead of listing them all out.

#### `propagate-environment` (run only, boolean)

Whether or not to automatically propagate all pipeline environment variables into the run container. Avoiding the need to be specified with environment.

**Important**: only pipeline environment variables will be propagated (what you see in the Buildkite UI, those listed in `$BUILDKITE_ENV_FILE`). This does not include variables exported in preceding `environment` hooks. If you wish for those to be propagated you will need to list them specifically or use `env-propagation-list`.

`BUILDKITE_AGENT_ENDPOINT` and any `BUILDKITE_REQUEST_HEADER_*` variables are also propagated when set, so `buildkite-agent` commands in the container reach the same Agent API as the host agent.

#### `propagate-aws-auth-tokens` (run only, boolean)

Whether or not to automatically propagate aws authentication environment variables into the Docker container. Avoiding the need to be specified with `environment`. This is useful for example if you are using an assume role plugin or you want to pass the role of an agent running in ECS or EKS to the Docker container.

Will propagate `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`, `AWS_REGION`, `AWS_DEFAULT_REGION`, `AWS_STS_REGIONAL_ENDPOINTS`, `AWS_WEB_IDENTITY_TOKEN_FILE`, `AWS_ROLE_ARN`, `AWS_CONTAINER_CREDENTIALS_FULL_URI`, `AWS_CONTAINER_CREDENTIALS_RELATIVE_URI`, and `AWS_CONTAINER_AUTHORIZATION_TOKEN`, only if they are set already.

When the `AWS_WEB_IDENTITY_TOKEN_FILE` is specified, it will also mount it automatically for you and make it usable within the container.

#### `propagate-gcp-auth-tokens` (run only, boolean)

Whether or not to automatically propagate gcp auth credentials into the Docker container. Avoiding the need to be specified with `environment`. This is useful if you are using a workload identity federation to impersonate a service account and you want to pass it to the Docker container. This is compatible with the `gcp-workload-identity-federation` plugin.

Will propagate `GOOGLE_APPLICATION_CREDENTIALS`, `CLOUDSDK_AUTH_CREDENTIAL_FILE_OVERRIDE` and `BUILDKITE_OIDC_TMPDIR` and also mount the dir specified by `BUILDKITE_OIDC_TMPDIR` into the container.

#### `command` (run only, array)

Sets the command for the Docker image, and defaults the `shell` option to `false`. Useful if the Docker image has an entrypoint, or doesn't contain a shell.

This option can't be used if your step already has a top-level, non-plugin `command` option present.

Examples: `[ "/bin/mycommand", "-c", "test" ]`, `["arg1", "arg2"]`

#### `shell` (run only, array or boolean)

Set the shell to use for the command. Set it to `false` to pass the command directly to the `docker-compose run` command. The default is `["/bin/sh", "-e", "-c"]` unless you have provided a `command`.

Example: `[ "powershell", "-Command" ]`

#### `skip-checkout` (boolean)

Whether to skip the repository checkout phase. This is useful for steps that use a pre-built image and will fail if there is no pre-built image.

**Important**: as the code repository will not be available in the step, you need to ensure that any files used (like the Docker Compose files or scripts to be executed) are present in some other way (like using artifacts or pre-baked into the images used).

#### `skip-build-if-exists` (build only, boolean)

Before building, check with `docker manifest inspect` whether the images a service is pushed to are already in the registry, and if they all are, skip building and pushing that service. The metadata for the service (and any `build-alias`) is still set to the existing image, so later `run` steps use it as if it had just been pushed. This is meant for build and push steps where the tag identifies the content of the image, like a hash of its Dockerfile:

```yaml
steps:
  - label: ":docker: Build the CI image"
    plugins:
      - docker-compose#v5.17.1:
          build: ci
          push: "ci:my.registry/ci:${CI_IMAGE_HASH}"
          skip-build-if-exists: true
```

Each service is checked on its own, and only the ones that are missing get built. Only `push` entries in the `service:image:tag` form can be checked, so a service pushed without a tag is always built. If the registry answers that the image does not exist the service is built and pushed as usual, and any other error (like the registry not being reachable) is printed as a warning and the service is built as if this option was off. Note that `docker manifest inspect` reports a registry refusing access (like wrong or expired credentials) the same way as a missing image, so in that case the service is built without a warning. With `bake`, the `image` of each service in the Compose config is checked instead.

Use it in a step that only builds and pushes, and `run` in a later step (with `require-prebuild` if you want). If `run` is in the same step, it doesn't find the existing image, because its metadata is only recorded at push time, so Compose builds or pulls the service anyway.

The default is `false`.

#### `skip-pull` (build and run only, boolean)

Completely avoid running any `pull` command. Images being used will need to be present in the machine from before or have been built in the same step. Could be useful to avoid hitting rate limits when you can be sure the operation is unnecessary. Note that it is possible other commands run in the plugin's lifecycle will trigger a pull of necessary images.

#### `workdir` (run only)

Specify the container working directory via `docker-compose run --workdir`. This option is also used by [`mount-checkout`](#mount-checkout-run-only-string-or-boolean) if it doesn't specify where to mount the checkout in the container.

Example: `/app`

#### `user` (run only)

Run as specified username or uid via `docker-compose run --user`.

#### `propagate-uid-gid` (run only, boolean)

Whether to match the user ID and group ID for the container user to the user ID and group ID for the host user. It is similar to specifying user: 1000:1000, except it avoids hardcoding a particular user/group ID.

Using this option ensures that any files created on shared mounts from within the container will be accessible to the host user. It is otherwise common to accidentally create root-owned files that Buildkite will be unable to remove, since containers by default run as the root user.

#### `mount-ssh-agent` (run only, boolean or string)

Whether to mount the ssh-agent socket (at `/ssh-agent`) from the host agent machine into the container or not. Instead of just `true` or `false`, you can specify absolute path in the container for the home directory of the user used to run on which the agent's `.ssh/known_hosts` will be mounted (by default, `/root`).

Default: `false`

#### `mount-buildkite-agent` (run only, boolean)

Whether to automatically mount the `buildkite-agent` binary and associated environment variables from the host agent machine into the container. This propagates `BUILDKITE_JOB_ID`, `BUILDKITE_BUILD_ID`, `BUILDKITE_AGENT_ACCESS_TOKEN`, the job API socket variables, and, when set, `BUILDKITE_AGENT_ENDPOINT` and any `BUILDKITE_REQUEST_HEADER_*` variables (such as the header that routes requests to the right Agent API shard).

When enabled, the plugin looks for `buildkite-agent` on the host's `PATH` unless `BUILDKITE_AGENT_BINARY_PATH` is set to a nonempty value. **Important:** A nonempty `BUILDKITE_AGENT_BINARY_PATH` tells the plugin to use that path, attempt the mount, and pass the associated agent environment variables, including `BUILDKITE_AGENT_ACCESS_TOKEN`, even when `mount-buildkite-agent` is `false`.

The plugin mounts the binary at `/usr/bin/buildkite-agent`. This mount is not supported for Windows containers. For Linux containers, use a Linux build compatible with the container's architecture.

Default: `false`

#### `mount-checkout` (run only, boolean or string)

The absolute path where to mount the current working directory which contains your checked out codebase.

If set to `true` it will mount onto `/workdir`, unless `workdir` is set, in which case that will be used.

Default: `false`

#### `buildkit-inline-cache` (optional, build-only, boolean)

Whether to pass the `BUILDKIT_INLINE_CACHE=1` build arg when building an image. Can be safely used in combination with `args`.

Default: `false`

#### `pull-retries` (run only, integer)

A number of times to retry failed docker pull. Defaults to 0.

#### `pull-timeout` (run only, integer)

Maximum seconds per attempt to pull the run service, services listed in `pull`, and their dependencies (unless `dependencies: false`). Disables further service image pulls during container startup. Minimum: `2`.

Compose v2 only. Cannot be combined with `skip-pull: true` or `pull-retries`. Excludes Dockerfile builds and image-backed volumes (`type: image`).

Default: unset (no timeout).

#### `pull-attempts` (run only, integer)

Total pull attempts, including the first. Requires `pull-timeout`. Minimum: `1` (no retries).

Failed attempts wait 5, 10, 20, then 30 seconds (capped), plus 0–5 seconds of random jitter. Exits with code **75** before starting containers if all attempts fail.

Default: `3`.

#### `push-metadata` (push or bake only, boolean)

Whether to set the metadata about the image for a service being pushed (by `push`, or by `build` with `bake` enabled).

Default: `true`.

#### `push-retries` (push only, integer)

A number of times to retry failed docker push. Defaults to 0.

#### `cache-from` (build only, string or array)

A list of images to attempt pulling before building in the format `service:CACHE-SPEC` to allow for layer re-use. Will be ignored if `no-cache` is turned on.

They will be mapped directly to `cache-from` elements in the build according to the spec so any valid format there should be allowed.

#### `cache-to` (build only, string or array)

A list of export locations to be used to share build cache with future builds in the format `service:CACHE-SPEC` to allow for layer re-use. Unsupported caches are ignored and do not prevent building images.

They will be mapped directly to `cache-to` elements in the build according to the spec so any valid format there should be allowed.

#### `cache-to-default-branch-only` (build only, boolean)

Only export the `cache-to` caches when the build is on the pipeline's default branch (`BUILDKITE_BRANCH` equals `BUILDKITE_PIPELINE_DEFAULT_BRANCH`). Builds of other branches still read `cache-from`, but skip `cache-to`, so they can't overwrite the cache that default-branch builds import. Pull requests run code that hasn't been reviewed yet, and a later default-branch build would reuse whatever layers they exported.

Tag builds also skip `cache-to`, because Buildkite sets `BUILDKITE_BRANCH` to the tag name for them. So does any build where the default branch can't be identified (`BUILDKITE_PIPELINE_DEFAULT_BRANCH` is empty), rather than risk letting an untrusted build overwrite the cache.

If `cache-per-branch` is also set, it takes precedence and this option is ignored.

The default is `false`.

#### `cache-per-branch` (build only, boolean)

Give builds of each branch their own registry cache, so they can't overwrite the cache that default-branch builds import. On the pipeline's default branch (`BUILDKITE_BRANCH` equals `BUILDKITE_PIPELINE_DEFAULT_BRANCH`), `cache-from` and `cache-to` are used as they are. On any other branch, the tag of every `type=registry` cache `ref` gets a branch suffix appended: the branch name with characters that aren't valid in a tag replaced by `-` and cut to 40 characters, followed by a short hash of the original branch name, e.g. `ref=registry/app:cache` becomes `ref=registry/app:cache-feature-x-53981c21` for the `feature/x` branch. The hash keeps branches such as `feature/x` and `feature-x` apart, and the original tag is shortened if needed so the suffix always fits Docker's 128-character tag limit. These builds then:

* import both their own branch cache and the default-branch cache;
* write only their own branch cache, and skip (with a message in the log) any `cache-to` entry that isn't a `type=registry` cache with a tagged `ref`.

Digest refs (`ref=registry/app@sha256:...`) have no tag to extend, so `cache-from` keeps them unchanged and `cache-to` skips them.

Tag builds write to a cache named after the tag, because Buildkite sets `BUILDKITE_BRANCH` to the tag name for them. Builds where the default branch can't be identified (`BUILDKITE_PIPELINE_DEFAULT_BRANCH` is empty) are treated as builds of another branch. Branch caches aren't removed when a branch is deleted, so consider a registry lifecycle policy that expires them.

This option takes precedence over `cache-to-default-branch-only`: if both are set, builds of other branches still write their own branch cache.

The default is `false`.

#### `target` (build only)

Allow for intermediate builds as if building with Docker's `--target VALUE` options.

Note that there is a single build command run for all services so the target value will apply to all of them.

#### `volumes` (run only, string or array)

A list of volumes to mount into the container. If a matching volume exists in the Docker Compose config file, this option will override that definition.

Volumes can also be mounted into every container the agent runs, without editing any pipeline, via the `BUILDKITE_DOCKER_DEFAULT_VOLUMES` agent environment variable. See [Agent-level defaults](#agent-level-defaults).

#### `expand-push-vars` (push only, boolean, unsafe)

When set to true, it will activate interpolation of variables in the elements within the `push` configuration array. When turned off (the default), attempting to use variables will fail as the literal `$VARIABLE_NAME` string will be used as the target..

:warning: **Important:** this is considered an unsafe option as the most compatible way to achieve this is to run the strings through `eval` which could lead to arbitrary code execution or information leaking if you don't have complete control of the pipeline

Note that rules regarding [environment variable interpolation](https://buildkite.com/docs/pipelines/environment-variables#runtime-variable-interpolation) apply here. That means that `$VARIABLE_NAME` is resolved at pipeline upload time, whereas `$$VARIABLE_NAME` will be at run time. All things being equal, you likely want to use `$$VARIABLE_NAME` on the variables mentioned in this option.

#### `expand-volume-vars` (run only, boolean, unsafe)

When set to true, it will activate interpolation of variables in the elements of the `volumes` configuration array. When turned off (the default), attempting to use variables will fail as the literal `$VARIABLE_NAME` string will be passed to the `-v` option.

:warning: **Important:** this is considered an unsafe option as the most compatible way to achieve this is to run the strings through `eval` which could lead to arbitrary code execution or information leaking if you don't have complete control of the pipeline

Note that rules regarding [environment variable interpolation](https://buildkite.com/docs/pipelines/environment-variables#runtime-variable-interpolation) apply here. That means that `$VARIABLE_NAME` is resolved at pipeline upload time, whereas `$$VARIABLE_NAME` will be at run time. All things being equal, you likely want to use `$$VARIABLE_NAME` on the variables mentioned in this option.

#### `graceful-shutdown` (run only, boolean)

Gracefully shuts down all containers via 'docker-compose stop`. When the job is cancelled or times out, this gets half of [`cleanup-timeout-on-cancel`](#cleanup-timeout-on-cancel-run-only-integer), but at least 2 seconds, before the containers are force-removed.

The default is `false`.

#### `leave-volumes` (run only, boolean)

Prevent the removal of volumes after the command has been run.

The default is `false`.

#### `cleanup-timeout-on-cancel` (run only, integer)

Maximum seconds the `pre-exit` cleanup may take when the job is cancelled or times out. Minimum: `2`.

The agent kills the job's processes once its [`cancel-signal-timeout`](https://buildkite.com/docs/agent/self-hosted/configure#cancel-signal-timeout) (10 seconds by default, counted from the cancel) runs out, and that includes the `pre-exit` hook. Killing the `docker` CLI doesn't stop the containers, so the cleanup force-removes the project's containers first, then runs `docker compose down --remove-orphans --timeout 0` with whatever time is left. With `graceful-shutdown`, containers get half of this time to stop.

Stopping and force-removing each get at least 2 seconds, so with `graceful-shutdown` and a value below `4`, the cleanup can take up to 4 seconds.

When the job isn't cancelled, the cleanup may take up to 90 seconds.

The default is half of the agent's `cancel-signal-timeout`, read from `BUILDKITE_CANCEL_SIGNAL_TIMEOUT` (agent v4) or `BUILDKITE_CANCEL_GRACE_PERIOD` (agent v3), with a minimum of 2 seconds. That's 5 seconds with the agent's default of 10, and it follows the agent's setting if you raise it.

#### `no-cache` (build and run only, boolean)

Build with `--no-cache`, causing Docker Compose to not use any caches when building the image. This will also avoid creating an override with any `cache-from` entries.

The default is `false`.

#### `build-parallel` (build only, boolean)

Build with `--parallel`, causing Docker Compose to run builds in parallel. Requires docker-compose `1.23+`.

The default is `false`.

#### `tty` (run only, boolean)

If set to true, allocates a TTY. This is useful in some situations TTYs are required.

The default is `false`.

#### `dependencies` (run only, boolean)

If set to false, runs with `--no-deps` and doesn't start linked services.

The default is `true`.

### `progress` (string)

If set, runs with `--progress VALUE` (can be any of: auto, tty, plain, json, quiet).

#### `pre-run-dependencies` (run only, boolean)

If `dependencies` are activated (which is the default), you can skip starting them up before the main container by setting this option to `false`. This is useful if you want compose to take care of that on its own at the expense of messier output in the run step.

#### `wait` (run only, boolean)

Whether to wait for dependencies to be up (and healthy if possible) when starting them up. It translates to using [`--wait` in the docker-compose up] command.

Defaults to `false`.

#### `ansi` (run only, boolean)

If set to false, disables the ansi output from containers.

The default is `true`.

#### `use-aliases` (run only, boolean)

If set to true, Docker Compose will use the service's network aliases in the network(s) the container connects to.

The default is `false`.

#### `disable-host-otel-tracing` (boolean)

Disables OpenTelemetry (OTEL) tracing on host-side docker-compose. This prevents unwanted "compose" traces from appearing in telemetry while preserving container-level tracing. This setting only affects the host execution environment and does not propagate the `OTEL_SDK_DISABLED` variable into containers.

The default is `false`.

#### `verbose` (boolean)

Sets `docker-compose` to run with `--verbose`

The default is `false`.

#### `quiet-pull` (run/push only, boolean)

During `run`, start up dependencies with `--quiet-pull` to prevent even more logs during that portion of the execution. Will also add `--quiet` if a `docker pull` is executed before a `push` step.

The default is `false`.

#### `quiet-push` (push only, boolean)

Will add `--quiet` to the `docker push` command to prevent such verbose logs.

The default is `false`.

#### `rm` (run only, boolean)

If set to true, Docker Compose will remove the primary container after run. Equivalent to `--rm` in docker-compose.

The default is `true`.

#### `run-labels` (run only, boolean)

If set to true, adds useful Docker labels to the primary container. See [Container Labels](docs/examples.md#container-labels) for more info.

The default is `true`.

#### `build-labels` (build only, string or array)

A list of `KEY=VALUE` strings that are passed through as service labels when image is being built. These will be merged with any service labels defined in the compose file.

:warning: Important: if any `VALUE` contains a line break it will cause unexpected behaviour (see [issue #476][i476])

[i476]: https://github.com/buildkite-plugins/docker-compose-buildkite-plugin/issues/476

#### `compatibility` (boolean)

If set to true, all Docker Compose commands will run with compatibility mode. Equivalent to `--compatibility` in Docker Compose.

The default is `false`.

Note that [the effect of this option changes depending on your Docker Compose CLI version](https://docs.docker.com/compose/cli-command-compatibility/#flags-that-will-not-be-implemented):

- in v1 it translates (composefile) v3 deploy keys to their non-swarm (composefile) v2 equivalents
- in v2 it will revert some behaviour to v1 as well, including (but not limited to):
  - [Character separator for container names](https://github.com/docker/compose/blob/a0acc20d883ce22b8b0c65786e3bea1328809bbd/cmd/compose/compose.go#L181)
  - [Not normalizing compose models (when running `config`)](https://github.com/docker/compose/blob/2e7644ff21f9ca0ea6fb5e8d41d4f6af32cd7e20/cmd/compose/convert.go#L69)

#### `entrypoint` (run only)

Sets the `--entrypoint` argument when running `docker compose`, can be set to an empty string.

#### `require-prebuild` (run only, boolean)

Make sure that images for the service being run and all specified in `pull` are found for the run step, fail the step otherwise. Note that specifying a `run-image` will skip this check for the service being run.

The default is `false`.

#### `service-ports` (run only, boolean)

If set to true, Docker Compose will run with the service ports enabled and mapped to the host. Equivalent to `--service-ports` in docker-compose.

The default is `false`.

#### `upload-container-logs` (run only)

Select when to upload container logs.

- `on-error` Upload logs for all containers when an error occurs
- `always` Always upload logs for all container
- `never` Never upload logs for all container

The default is `on-error`.

#### `cli-version` (string or integer)

If set to `1`, plugin will use `docker-compose` (that is deprecated and unsupported) to execute commands; otherwise it will default to version `2`, using `docker compose` instead.

#### `buildkit` (build only, boolean)

Assuming you have a compatible Docker installation and configuration in the agent, activating this option would setup the environment for the `docker compose build` call to use BuildKit. Note that this should only be necessary if you are using `cli-version` 1 (version 2 already uses buildkit by default).

You may want to also add `BUILDKIT_INLINE_CACHE=1` to your build arguments (`args` option in this plugin), but know that [there are known issues with it](https://github.com/moby/buildkit/issues/2274).

#### `bake` (build only, boolean)

Build the services with [`docker buildx bake`](https://docs.docker.com/build/bake/) instead of `docker compose build`, pushing the resulting image(s) straight to the registry (`bake --push`) rather than loading them into the local Docker daemon.

This is useful with the `docker-container` and `remote` build [drivers](https://docs.docker.com/build/builders/drivers/): with those drivers the built image lives in BuildKit's own store, so `docker compose build` must export it as a tarball and import it into the daemon before it can be pushed. For large images — Windows containers are the extreme case, with multi-gigabyte base layers — that load dominates the step even on a full cache hit. Pushing directly from BuildKit skips it entirely.

The Compose config (including the generated override file) is first resolved with `docker compose config` and handed to bake as a single file, so relative build contexts and `.env` files resolve exactly as they do for `docker compose build`, and the image tags, `cache-from`, `cache-to`, `target` and `build-labels` options are honored. `builder`, `no-cache`, `skip-pull`, `ssh`, `buildkit-inline-cache` and `args` are honored too. Because the image is pushed rather than loaded, the pushed image is recorded in the build metadata (unless `push-metadata` is `false`) so later `run` steps use it, just like a regular `push`.

Notes:

- The service must define an `image` with a registry reference to push to, and the agent must be authenticated for that registry.
- Every service listed in `build` must have a `build` section; bake fails on services that only define an `image`.
- As bake pushes during the build, `push` must not be used in the same step: with the `docker-container` and `remote` drivers the image is never loaded into the daemon, so a `push` would not find it. The plugin fails early if both are set.
- `docker buildx bake` always uses BuildKit, independently of the `cli-version` and `buildkit` options.
- `with-dependencies` is not supported with bake (bake only builds the targets it is given); list the dependent services in `build` instead.
- `build-parallel` has no effect with bake, which always builds its targets in parallel.
- bake is invoked directly rather than through `docker compose`, so the `progress`, `push-retries`, `verbose`, `ansi`, `compatibility` and `disable-host-otel-tracing` options do not apply to the bake command itself (they still apply to the `docker compose config` call that resolves the configuration).

Default: `false`

#### `ssh` (build only, boolean or string)

It will add the `--ssh` option to the build command with the passed value (if `true` it will use `default`). Note that it assumes you have a compatible Docker installation and configuration in the agent (meaning you are using BuildKit and it is correctly setup).

#### `with-dependencies` (build only, boolean)

If set to true, Docker Compose will build with the `--with-dependencies` option which will also build dependencies transitively.

The default is `false`.

### `builder` (object)

Defines the properties required for creating, using and removing Builder Instances. If not set, the default Builder Instance on the Agent Instance will be used.

#### `Options to use for configuring builder instances`

##### `bootstrap` (boolean)

If set to true, will boot builder instance after creation. Optional when using `create`.

The default is `true`.

##### `create` (boolean)

If set to true, will use `docker buildx create` to create a new Builder Instance using the propeties defined. If a Builder Instance with the same `name` already exists, it will not be recreated.

The default is `false`.

##### `create-retries` (integer)

Number of times to retry creating the builder instance if it fails. This is useful to handle transient errors during builder creation.

The default is `3`.

##### `debug` (boolean)

If set to true, enables debug logging during creation of builder instance. Optional when using `create`.

The default is `false`.

##### `driver`

If set will create a Builder Instance using the selected Driver and use it. Available Drivers:

- `docker-container` creates a dedicated BuildKit container using Docker.
- `kubernetes` creates BuildKit pods in a Kubernetes cluster.
- `remote` connects directly to a manually managed BuildKit daemon.

More details on different [Build Drivers](https://docs.docker.com/build/builders/drivers/).

##### `driver-opt`

Commas separated, Key-Value pairs of driver-specific options to configure the Builder Instance when using `create`. Available options for each Driver:

- [docker-container](https://docs.docker.com/build/builders/drivers/docker-container/)
- [kubernetes](https://docs.docker.com/build/builders/drivers/kubernetes/)
- [remote](https://docs.docker.com/build/builders/drivers/remote/)

Example: `memory=100m,cpuset-cpus=1`

##### `keep-daemon` (boolean)

If set to true, will keep the BuildKit daemon running after the buildx context (Builder) is removed. This is useful when you manage BuildKit daemons and buildx contexts independently. Only supported by the `docker-container` and `kubernetes` drivers. Optional when using `remove`.

The default is `false`.

##### `keep-state` (boolean)

If set to true, will keep BuildKit state so it can be reused by a new Builder with the same name, persisting the driver's cache. Currently, only supported by the `docker-container` driver. Optional when using `remove`.

The default is `false`.

##### `name`

Sets the name of the Builder instance to create or use. Required when using `create` or `use` builder paramaters.

##### `platform`

Commas separated, fixed platforms for builder instance. Optional when using `create`.

Example: `linux/amd64,linux/arm64`

##### `remote-address`

Address of remote builder instance. Required when using `driver: remote`.

Example: `tcp://localhost:1234`

##### `remove` (boolean)

If set to true will stop and remove the Builder Instance specified by `name`.

The default is `false`.

##### `use` (boolean)

If set to true will use Builder Instance specified by `name`.

The default is `false`.

### Agent-level defaults

The following are not plugin options: they are environment variables read from the agent's own environment when the `run` command executes. Exporting them from an agent `environment` or `pre-command` hook applies volumes and environment variables to each `run` container, on every pipeline, without editing any pipeline's configuration.

Both are `;` (semicolon) delimited lists. Each entry is trimmed of leading and trailing whitespace and empty entries are ignored, so stray or repeated delimiters are harmless. Entries cannot contain a literal `;` or a newline: a `;` always splits entries, and everything after the first newline is silently dropped, so neither variable can carry a value such as a multiline key. That makes it safe for several hooks to append to the same variable, even when none of them ran first:

```bash
export BUILDKITE_DOCKER_DEFAULT_VOLUMES="/usr/local/bin/my-tool:/usr/local/bin/my-tool:ro; ${BUILDKITE_DOCKER_DEFAULT_VOLUMES:-}"
```

If either variable is unset or empty, nothing is added.

#### `BUILDKITE_DOCKER_DEFAULT_VOLUMES` (run only)

A list of mounts in the raw `-v` syntax, each passed to the container as a `-v` argument. (Ex. `buildkite:/buildkite;./app:/app`). Suffixes such as `:ro` are passed through as-is.

The first `./` in an entry is replaced with the job's working directory (the checkout), so `./app:/app` mounts the repository's `app` directory. If the step activates the (unsafe) `expand-volume-vars` option, variables in these entries are interpolated as well.

These mounts are added in addition to the step's `volumes` option; the agent-level list does not replace what a pipeline configures.

```bash
# in the agent's environment hook
export BUILDKITE_DOCKER_DEFAULT_VOLUMES="/usr/local/bin/build-helper:/usr/local/bin/build-helper:ro;/etc/ssl/certs/internal-ca.crt:/etc/ssl/certs/internal-ca.crt:ro"
```

#### `BUILDKITE_DOCKER_DEFAULT_ENVIRONMENT` (run only)

A list of environment variables, each passed to the container as an `-e` argument. Entries can be a bare `KEY`, whose value is inherited from the agent environment, or an explicit `KEY=VALUE`. A value may contain spaces (`KEY=some value`); only the entry's leading and trailing whitespace is trimmed.

These are added after every other environment variable source the plugin propagates: the step's `env`/`environment`, `propagate-environment`, `propagate-aws-auth-tokens`, `propagate-gcp-auth-tokens` and `env-propagation-list` options. Where the same key is also set by one of those, the agent-level entry is the last `-e` Docker receives and is the one that applies.

```bash
# in the agent's environment hook
export BUILDKITE_DOCKER_DEFAULT_ENVIRONMENT="DOCKER_REGISTRY=registry.internal.example.com;OTEL_EXPORTER_OTLP_ENDPOINT=http://otel-collector.internal:4318;HTTPS_PROXY"
```

## Developing

To run the tests:

```bash
docker compose run --rm tests bats tests tests/v1
```

## License

MIT (see [LICENSE](LICENSE))
