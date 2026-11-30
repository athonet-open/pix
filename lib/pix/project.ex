defmodule Pix.Project do
  @moduledoc """
  Defines Pix projects.

  A Pix project is defined by calling `use Pix.Project` in a module placed in `.pix.exs`:

  ```elixir
  defmodule MyApp.Pix.Project do
    use Pix.Project

    @impl true
    def project do
      %{
        pipelines: %{
          "elixir" => %{
            from: %{
              git: "git@github.com:user/group/repo.git",
              ref: "v1.0",
              sub_dir: "pipeline/elixir"
            },
            default_args: %{
              "ELIXIR_APP_NAME" => "myapp"
            },
            default_targets: [
              "elixir.format",
              "elixir.credo",
              "elixir.dialyzer",
              "elixir.test"
            ]
          },
          "deploy_aws" => %{
            from: %{
              path: "pipelines/deploy",
              sub_dir: "aws"
            },
            default_args: %{
              "AWS_REGION" => "eu-west-1"
            },
            default_targets: [
              "deploy.plan",
              "deploy.apply"
            ]
          }
        }
      }
    end
  end
  ```

  ## Project Configuration

  The project configuration returned by `c:project/0` must conform to a `t:Pix.Config.pix_exs/0` map.

  ### Pipeline Sources

  Pipeline sources can be defined in two ways:

  1. From a Git repository:

  ```elixir
  from: %{
    git: "git@github.com:user/group/repo.git",
    ref: "v1.0",                    # Git reference (branch, tag, commit)
    sub_dir: "pipeline/elixir"      # Optional subdirectory containing pipeline.exs
  }
  ```

  2. From a local path:

  ```elixir
  from: %{
    path: "pipelines/deploy",       # Local directory path
    sub_dir: "aws"                  # Optional subdirectory containing pipeline.exs
  }
  ```

  ### Pipeline Arguments

  `default_args` is optional. It sets the default build arguments of the pipeline:

  ```elixir
  default_args: %{
    "AWS_REGION" => "eu-west-1",
    "ANOTHER_ARG" => "value"
  }
  ```

  ### Built-in Variables

  The following built-in variables are automatically available in all pipelines both as environment variables and as build ARGS in the pipeline:

  - `PIX_PROJECT_NAME`: Name of the current Git project
  - `PIX_COMMIT_SHA`: Current Git commit SHA
  - `PIX_PIPELINE_TARGET`: Name of the current pipeline target being executed
  - `PIX_HOST_OS`: host OS Name (`uname -s`, ie. Darwin, Linux, ...)
  - `PIX_HOST_USERID`: host user ID (`id -u`)
  - `PIX_HOST_GROUPID`: host group ID (`id -g`)

  If the pipeline is defined from a local path, the following variables are also available:

  - `PIX_PIPELINE_FROM_PATH`
  - `PIX_PIPELINE_FROM_SUB_DIR`

  If the pipeline is defined from a Git repository, the following variables are also available:

  - `PIX_PIPELINE_FROM_GIT_REPO`
  - `PIX_PIPELINE_FROM_GIT_REF`
  - `PIX_PIPELINE_FROM_GIT_SUB_DIR`

  ### Pipeline Targets

  Default targets define which pipeline targets `pix run PIPELINE` runs when no `--target` is given.
  `default_targets` is optional. If a pipeline has no default targets, `pix run PIPELINE` requires `--target`:

  ```elixir
  default_targets: [
    "target1",
    "target2"
  ]
  ```
  """

  defmacro __using__(_opts) do
    quote do
      @behaviour unquote(__MODULE__)
    end
  end

  @callback project() :: Pix.Config.pix_exs()

  @typedoc """
  The run spec of a pipeline: what `pix run PIPELINE` gives to BuildKit, except the build contexts.

  - `dockerfile` - the Dockerfile of the default targets, as `pix run` builds it.
  - `build_args` - the build args that the Dockerfile declares (in the global scope or in any
    stage), with the values that `pix run` passes: the default args, the built-in variables and
    the values of `--arg`. The build args that BuildKit uses without a declaration (the proxy
    args, `SOURCE_DATE_EPOCH` and `BUILDKIT_*`) are included when `pix run` passes them.
  - `platform` - the platform of the build, e.g. `linux/amd64`.
  """
  @type run_spec() :: %{
          dockerfile: String.t(),
          build_args: Pix.Config.args(),
          platform: String.t()
        }

  @doc """
  Returns the run spec of `pix run PIPELINE` for the pipeline `pipeline_name` of the loaded
  project, without options on the command line. The `cli_opts` of the `run` command in the user
  settings apply.

  Call it in the pix runtime, after pix loaded the project, e.g. from `c:Pix.Pipeline.Project.pipeline_spec/1`.
  Like `pix run`, it stops pix with an error when the pipeline does not exist or has no default
  targets.
  """
  @spec run_spec(Pix.Config.pipeline_name()) :: run_spec()
  def run_spec(pipeline_name) do
    config = Pix.Config.loaded()

    if config == nil do
      Pix.Report.error("No project loaded, run_spec/1 needs the project that pix loads from .pix.exs\n")
      System.halt(1)
    end

    case config.pipelines do
      %{^pipeline_name => pipeline} ->
        Pix.Pipeline.run_spec(pipeline, Pix.UserSettings.get().command.run.cli_opts)

      pipelines ->
        Pix.Report.error("Unknown pipeline #{inspect(pipeline_name)}\n")
        Pix.Report.error("Available pipelines #{inspect(Map.keys(pipelines))}\n")
        System.halt(1)
    end
  end
end
