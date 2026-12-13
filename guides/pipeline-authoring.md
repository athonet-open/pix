# Pipeline Authoring Guide

This guide walks you through writing a `pipeline.exs` file — the programmatic definition of a Pix pipeline.

## Overview

A pipeline is a Docker multistage build defined in Elixir using the `Pix.Pipeline.SDK`.
The pipeline file lives in `pipeline.exs` and defines exactly one module that `use`s `Pix.Pipeline.Project`.

```elixir
defmodule MyApp.Pipeline do
  use Pix.Pipeline.Project
  import Pix.Pipeline.SDK

  @impl true
  def pipeline_spec(_input) do
    pipeline("myapp",
      description: "Build and test MyApp",
      dockerignore: [".git", "_build", "deps"]
    )
    |> stage("deps", from: "elixir:1.18", private: true)
    |> copy(["mix.exs", "mix.lock"], ".")
    |> run("mix deps.get")
    |> stage("test", from: "deps")
    |> copy(["config", "lib", "test"], ".")
    |> run("mix test --cover")
    |> output("/app/_build/test/cover")
  end
end
```

## Key concepts

### Stages

Each `stage/3` call starts a new `FROM … AS <name>` block. Stages support three flags:

| Option      | Default | Purpose |
|-------------|---------|---------|
| `:from`     | `"scratch"` | Base image or another stage name |
| `:private`  | `false` | When `true`, the stage is hidden from `pix run` / `pix ls` |
| `:cache`    | `true`  | When `false`, the stage is always rebuilt from scratch |

Private stages are useful for shared base layers that should not be run independently.

### Instructions

The SDK exposes one function per Dockerfile command:
`run/3`, `copy/4`, `add/4`, `env/2`, `arg/3`, `global_arg/3`, `workdir/2`, `cmd/2`,
`entrypoint/2`, `user/2`, `expose/2`, `volume/2`, `label/2`, `shell/2`,
`healthcheck/3`, `stopsignal/2`.

Refer to `Pix.Pipeline.SDK` for full API documentation.

### Outputs

Declare stage output artifacts with `output/2`:

```elixir
|> stage("docs", from: "build")
|> run("mix docs")
|> output("/app/doc")
```

Running `pix run --output PIPELINE` copies declared outputs to `.pipeline/output/` on the host.

### Build arguments

Use `arg/3` for stage-scoped arguments and `global_arg/3` for arguments available to all stages:

```elixir
pipeline("myapp")
|> global_arg("ELIXIR_VERSION", "1.17")
|> stage("build", from: "elixir:${ELIXIR_VERSION}")
|> arg("MIX_ENV", "prod")
```

Arguments can be overridden at runtime with `pix run --arg KEY=value`.

To require an argument without a default value, combine `arg/3` with
`Pix.Pipeline.SDK.Extra.assert_required_arg/2`:

```elixir
import Pix.Pipeline.SDK.Extra

|> arg("DEPLOY_TARGET")
|> assert_required_arg("DEPLOY_TARGET")
```

### Pipeline generated from the arguments

The `c:Pix.Pipeline.Project.pipeline_spec/1` callback receives a `Pix.Pipeline.Spec.Input` struct.
Its `:args` field holds the arguments of the pipeline, so the Dockerfile can be built dynamically
from them:

- the `default_args` of the pipeline in `.pix.exs`,
- the built-in variables (see below), except `PIX_PIPELINE_TARGET`, which depends on the
  generated pipeline,
- for `pix run` and `pix shell`, the `--arg` values of the command line, which take precedence.
  `--arg NAME` with no value takes the environment variable `NAME`, as `docker build` does.

`pix ls`, `pix graph` and the shell completion use the `default_args` and the built-in variables.

```elixir
@impl true
def pipeline_spec(%{args: args}) do
  paths = String.split(Map.get(args, "PATHS", ""))
  pipeline = pipeline("myapp") |> stage("build", from: "elixir:1.18")

  Enum.reduce(paths, pipeline, &copy(&2, &1, "/app/#{&1}"))
end
```

### Pipeline context (`pipeline_ctx`)

When the pipeline itself ships supporting files (scripts, configuration), copy them
using the pipeline context:

```elixir
|> copy("setup.sh", "/opt/", from: pipeline_ctx())
```

The pipeline context is the root directory of the pipeline source: the `path` of a local
source, or the checkout of a git source. It does not include `sub_dir`, and it is not the
project root. When `sub_dir` is set, give paths relative to the source root:

```elixir
# from: %{path: "pipelines/deploy", sub_dir: "aws"}
# copies pipelines/deploy/aws/setup.sh
|> copy("aws/setup.sh", "/opt/", from: pipeline_ctx())
```

### Docker access

A `RUN` with `docker: true` has access to the Docker daemon of the host. The Docker CLI and the
Docker client libraries in the command find it through `DOCKER_HOST`. The command can start the
containers that it needs next to the build, for example the services of integration tests, and
removes them when it is done. It reaches a container by its IP on the `bridge` network, or a port
that the container publishes on the host at `PIX_DOCKER_GATEWAY`:

```elixir
|> stage("integration", from: "build")
|> run("mix test --only integration", docker: true)
```

`pix run`, and `pix shell` for the shell image, start the Docker access proxy only when they build a
stage with such a `RUN`, or a stage that depends on one. `pix ls --verbose`, `pix ls --format json` and `pix graph` show the stages with
Docker access. The address of the proxy and the gateway are not part of the cache key: a `RUN` with unchanged
inputs comes from the cache.

The command gets root access to the host, and so does every `RUN` on the Docker daemon while the
proxy lives: see "Docker access" in `Pix.Pipeline.SDK.run/3` for the requirements on the builder
and the security exposure.

### Here-documents

Use the `~h` sigil for multi-line shell scripts that need `if`/`for` or quotes:

```elixir
|> run(~h"""
  if [ "$ENV" = "prod" ]; then
    mix release
  fi
""")
```

### Dockerignore

Pass `:dockerignore` to `pipeline/2` to exclude files from the Docker build context:

```elixir
pipeline("myapp", dockerignore: [".git", "_build", "deps", "node_modules"])
```

The patterns apply to the main build context, the project root, for every stage of the pipeline.
`pix spec` prints them in the run spec.

#### Allow-list

To give the build only the paths that it reads, write the dockerignore as an allow-list: `**`
first, which excludes everything, then `!<path>` for each path that the build may read, then the
patterns that exclude again inside those paths:

```elixir
pipeline("myapp",
  dockerignore: [
    "**",
    "!apps/myapp",
    "!libs/common",
    "**/_build",
    "**/deps"
  ]
)
```

The allow-list relies on two rules of the dockerignore:

- The last pattern that matches a path wins: `!keep` then `keep/x` leaves `keep/x` out; `keep/x`
  then `!keep` puts it back in.
- A copy of an exact path outside the allow-list fails with "not found".

The allow-list does not check a copy with a glob: a glob whose matches are all outside the
allow-list can copy nothing and succeed. The files that a glob copies must be inside the
allow-list.

### Parser directives

Pass `:directives` to `pipeline/2` for Dockerfile parser directives (e.g. custom syntax):

```elixir
pipeline("myapp", directives: ["syntax=docker/dockerfile:1.4"])
```

## Shell support

Optionally implement the `c:Pix.Pipeline.Project.shell/3` callback to enable
`pix shell PIPELINE`:

```elixir
@impl true
def shell(pipeline, shell_stage, from_target) do
  from_target = if from_target == :default, do: "deps", else: from_target

  pipeline
  |> stage(shell_stage, from: from_target)
  |> run("apk add --no-cache bash")
  |> cmd(["bash"])
end
```

The `from_target` is `:default` unless the user passes `--target`.

## Built-in variables

Pix automatically injects several variables into every pipeline. See the
"Built-in Variables" section in `Pix.Project` for the full list.

## Project integration

The project's `.pix.exs` file (see `Pix.Project`) references your pipeline and
supplies default arguments and targets:

```elixir
defmodule MyApp.Pix.Project do
  use Pix.Project

  @impl true
  def project do
    %{
      pipelines: %{
        "myapp" => %{
          from: %{path: "."},
          default_args: %{"MIX_ENV" => "test"},
          default_targets: ["test"]
        }
      }
    }
  end
end
```

## Visualising the pipeline

Use `pix graph PIPELINE` to render the stage dependency graph, or
`pix graph --format dot PIPELINE` to export a Graphviz DOT file.
