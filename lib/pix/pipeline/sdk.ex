defmodule Pix.Pipeline.SDK do
  @moduledoc """
  Provides APIs for building Dockerfiles pipelines programmatically.

  The names of the functions map to the [Dockerfile](https://docs.docker.com/engine/reference/builder/) commands.
  Some of the functions have additional options to extend the functionality of the commands (eg. `private` and `cache` in `stage/2`)
  and some functions are extension to the commands (eg. `output/2`).

  For example:

  ```elixir
  import Pix.Pipeline.SDK

  pipeline =
    pipeline("gohello", description: "My pipeline description")
    |> stage("build", from: "golang:1.23", private: true)
    |> copy("hello.go", ".")
    |> run("go build -o hello hello.go")
    |> stage("app", from: "scratch")
    |> copy("hello", ".", from: "build")
    |> cmd(["/hello"])

  pipeline
  |> dump()
  |> IO.puts()
  ```

  ## Output

  ```Dockerfile
  FROM golang:1.23 AS build
  COPY hello.go .
  RUN go build -o hello hello.go

  FROM scratch AS app
  COPY --from="build" hello .
  CMD ["/hello"]
  ```
  """

  @typedoc ~S'A Dockerfile command name (e.g. `"RUN"`, `"COPY"`).'
  @type command :: String.t()

  @typedoc "Instruction-level options (e.g. `from:`, `chmod:`) passed to Dockerfile commands."
  @type options :: Keyword.t()

  @typedoc "Instruction arguments — the positional parts after the command and options."
  @type iargs :: [String.t(), ...]

  @typedoc "Build arguments as a map of name to metadata (default value and optional description)."
  @type args() :: %{
          (name :: String.t()) => %{default: nil | String.t(), description: nil | String.t()}
        }

  @typedoc "A single Dockerfile instruction: `{command, options, args}`."
  @type instruction :: {command(), options(), iargs()}

  defmodule Stage do
    @moduledoc """
    Represents a single stage in a `Pix.Pipeline.SDK` pipeline.

    Each stage corresponds to a `FROM … AS <name>` block in the generated Dockerfile.
    Stages carry their own instructions, build arguments, and declared output artifacts.

    Key properties:

      * `:private` — when `true` the stage is an internal build dependency and won't
        appear as a selectable target in `pix run` or `pix ls`.
      * `:cache` — when `false` the stage is rebuilt from scratch on every run
        (equivalent to `--no-cache-filter`).
      * `:outputs` — file paths declared via `Pix.Pipeline.SDK.output/2` that are
        exported when running with `--output`.
      * `:docker_access` — `true` when a `RUN` of the stage has Docker access
        (`docker: true` in `Pix.Pipeline.SDK.run/3`).
    """

    @enforce_keys [
      :stage,
      :instructions,
      :args_,
      :outputs,
      :description,
      :private,
      :cache,
      :docker_access
    ]
    defstruct @enforce_keys

    @typedoc "A pipeline stage with its instructions, arguments, outputs, and metadata."
    @type t :: %__MODULE__{
            stage: String.t(),
            instructions: [Pix.Pipeline.SDK.instruction()],
            args_: Pix.Pipeline.SDK.args(),
            outputs: [Path.t()],
            description: nil | String.t(),
            private: boolean(),
            cache: boolean(),
            docker_access: boolean()
          }
  end

  @enforce_keys [:name]
  defstruct @enforce_keys ++ [description: "", args: [], stages: [], args_: %{}, dockerignore: [], directives: []]

  @typedoc "The pipeline definition — a named collection of stages, global args, and metadata."
  @type t :: %__MODULE__{
          name: String.t(),
          description: String.t(),
          args: [instruction()],
          stages: [Stage.t()],
          args_: args(),
          dockerignore: [String.t()],
          directives: [String.t()]
        }

  @doc """
  Build context name of the pipeline context.

  The pipeline context is the root directory of the pipeline source: the `path` of a local
  source, or the checkout of a git source. It does not include `sub_dir`.

  `#{inspect(__MODULE__)}.copy("foo.sh", ".", from: #{inspect(__MODULE__)}.pipeline_ctx())`
  """
  @spec pipeline_ctx :: String.t()
  def pipeline_ctx, do: "pipeline_ctx"

  @doc false
  @spec docker_access_secret_id :: String.t()
  def docker_access_secret_id, do: "pix_docker_access"

  @doc false
  @spec docker_gateway_secret_id :: String.t()
  def docker_gateway_secret_id, do: "pix_docker_gateway"

  @doc """
  Creates a new pipeline.

  ## Options

  - `description` - optional pipeline description
  - `dockerignore` - optional list of files and directories to ignore in the context
  - `directives` - optional list of [parser directives](https://docs.docker.com/reference/dockerfile/#parser-directives), ie `syntax=docker/dockerfile:1.4`
  """
  @spec pipeline(
          name :: String.t(),
          [{:description, String.t()} | {:dockerignore, [String.t()]} | {:directives, [String.t()]}]
        ) :: t()
  def pipeline(name, options \\ []) do
    options = Keyword.validate!(options, description: "", dockerignore: [], directives: [])

    %__MODULE__{
      name: name,
      description: options[:description],
      dockerignore: options[:dockerignore],
      directives: options[:directives]
    }
  end

  @doc """
  Starts a new stage [`FROM`](https://docs.docker.com/reference/dockerfile/#from) the given base image.

  ```elixir
  stage("build", from: "golang:1.23")
  ```

  the optional `private` and `cache` options can be used to control the behavior of the stage:

  - `description` - optional stage description
  - `private` - optional (default `false`), the stage will not be accessible as a build target, only from other stages.
  - `cache` - optional (default `true`), the stage will be cached, the stage will be built from scratch every time if set to `false`.
  """
  @spec stage(t(), stage_name :: String.t(), [
          {:from, String.t()} | {:description, String.t()} | {:private, boolean()} | {:cache, boolean()}
        ]) :: t()
  def stage(%__MODULE__{stages: stages} = pipeline, stage_name, options \\ []) do
    options = Keyword.validate!(options, from: "scratch", description: nil, private: false, cache: true)

    new_stage = %Stage{
      stage: stage_name,
      description: options[:description],
      private: options[:private],
      cache: options[:cache],
      docker_access: false,
      args_: %{},
      outputs: [],
      instructions: []
    }

    %__MODULE__{pipeline | stages: [new_stage | stages]}
    |> append_instruction("FROM", ["#{options[:from]} AS #{stage_name}"])
  end

  @doc """
  Declare a stage output artifact.

  This function doesn't add any instruction to the Dockerfile.
  It's used to declare the output of the stage.
  """
  @spec output(t(), Path.t() | [Path.t(), ...]) :: t()
  def output(%__MODULE__{stages: []}, _path), do: raise_no_stage()

  def output(%__MODULE__{} = pipeline, path) do
    {_, pipeline} =
      get_and_update_in(
        pipeline,
        [Access.key!(:stages), Access.at!(0), Access.key!(:outputs)],
        &{&1, &1 ++ List.wrap(path)}
      )

    pipeline
  end

  @doc """
  Adds a [`RUN`](https://docs.docker.com/reference/dockerfile/#run) instruction.

  For [Here-documents](https://docs.docker.com/reference/dockerfile/#here-documents) string see `sigil_h/2`.

  The options are the flags of the `RUN` instruction (e.g. `mount: "type=cache,target=/root/.cache"`), and:

  - `docker` - optional (default `false`), when `true` the command has access to the Docker daemon
    that runs the build, see "Docker access" below.

  ## Docker access

  A `RUN` with `docker: true` gets the address of the Docker API in `DOCKER_HOST`: the Docker CLI
  and the Docker client libraries in the command use the Docker daemon of the host. The command can
  start containers next to the build, for example the services that its tests need.

  ```elixir
  run("make integration-test", docker: true)
  ```

  When a stage that `pix run` builds, or that `pix shell` builds for the shell image, has such a
  `RUN`, pix starts a proxy container on the `bridge` network of the Docker daemon, which forwards
  the Docker API to the Docker socket of the host. The proxy lives as long as the builds of
  `pix run`, or the build of the shell image. A command that builds no such stage starts nothing.

  `DOCKER_HOST` reaches the command as a build secret
  (`--mount=type=secret,id=pix_docker_access,env=DOCKER_HOST`), and so does `PIX_DOCKER_GATEWAY`
  (`--mount=type=secret,id=pix_docker_gateway,env=PIX_DOCKER_GATEWAY`), the IP of the gateway of the
  `bridge` network. Neither is part of the build cache key, so the `RUN` is cached as usual.

  A container that the command starts is not part of the build: the command removes it when it no
  longer needs it. When the build stops the command before that (a failure of the build, Ctrl-C),
  the container stays, unless a Docker client library of the command removes the containers of a
  process that ends (for example with a reaper container).

  The daemon is the one of the host: a path in a bind mount of such a container is a path of the
  host, not of the build. The command reaches the container by its IP on the `bridge` network, or by
  a port that the container publishes on the host, at `PIX_DOCKER_GATEWAY`: not at the host of
  `DOCKER_HOST`, the proxy, which publishes no port. A firewall of the host can block the gateway.

  Docker access needs:

  - a builder with the `docker` driver, or with the `docker-container` driver on the Docker daemon
    of the host;
  - a BuildKit whose Dockerfile frontend is 1.10 or later (secret mounts with `env=`).

  The command gets the whole Docker API, which is root access to the host. `docker: true` gives the
  address of the proxy, it does not restrict who connects: the proxy has no authentication, and
  while it lives, every `RUN` of every build on the Docker daemon (the other stages of the pipeline
  included) and every container on the `bridge` network can reach it. Use Docker access only when
  all of them are trusted.
  """
  @spec run(t(), command :: String.t() | [String.t(), ...], options()) :: t()
  def run(%__MODULE__{} = pipeline, command, options \\ []) do
    {docker_access, options} = Keyword.pop(options, :docker, false)

    if docker_access do
      mounts = [
        mount: "type=secret,id=#{docker_access_secret_id()},env=DOCKER_HOST",
        mount: "type=secret,id=#{docker_gateway_secret_id()},env=PIX_DOCKER_GATEWAY"
      ]

      %__MODULE__{stages: [%Stage{} = stage | rest_stages]} =
        pipeline = append_instruction(pipeline, "RUN", options ++ mounts, shell_or_exec_form(command))

      %__MODULE__{pipeline | stages: [%Stage{stage | docker_access: true} | rest_stages]}
    else
      append_instruction(pipeline, "RUN", options, shell_or_exec_form(command))
    end
  end

  @doc """
  Adds a [`CMD`](https://docs.docker.com/reference/dockerfile/#cmd) instruction.
  """
  @spec cmd(t(), command :: String.t() | [String.t()]) :: t()
  def cmd(%__MODULE__{} = pipeline, command) do
    append_instruction(pipeline, "CMD", [], shell_or_exec_form(command))
  end

  @doc """
  Adds a [`LABEL`](https://docs.docker.com/reference/dockerfile/#label) instruction.
  """
  @spec label(t(), labels :: Enumerable.t({String.t(), String.t()})) :: t()
  def label(%__MODULE__{} = pipeline, labels) do
    labels = Enum.map(labels, fn {k, v} -> "#{inspect(k)}=#{inspect(v)}" end)
    append_instruction(pipeline, "LABEL", [], labels)
  end

  @doc """
  Adds a [`EXPOSE`](https://docs.docker.com/reference/dockerfile/#expose) instruction.
  """
  @spec expose(t(), port :: String.t()) :: t()
  def expose(%__MODULE__{} = pipeline, port) do
    append_instruction(pipeline, "EXPOSE", [], [port])
  end

  @doc """
  Adds a [`ENV`](https://docs.docker.com/reference/dockerfile/#env) instruction.
  """
  @spec env(t(), envs :: Enumerable.t({String.t() | atom(), String.t()})) :: t()
  def env(%__MODULE__{} = pipeline, envs) do
    envs = Enum.map(envs, fn {k, v} -> "#{k}=#{inspect(v)}" end)
    append_instruction(pipeline, "ENV", [], envs)
  end

  @doc """
  Adds a [`ADD`](https://docs.docker.com/reference/dockerfile/#add) instruction.
  """
  @spec add(t(), source :: String.t() | [String.t(), ...], destination :: String.t(), options()) ::
          t()
  def add(%__MODULE__{} = pipeline, source, destination, options \\ []) do
    append_instruction(pipeline, "ADD", options, List.wrap(source) ++ [destination])
  end

  @doc """
  Adds a [`COPY`](https://docs.docker.com/reference/dockerfile/#copy) instruction.
  """
  @spec copy(t(), source :: String.t() | [String.t(), ...], destination :: String.t(), options()) ::
          t()
  def copy(%__MODULE__{} = pipeline, source, destination, options \\ []) do
    append_instruction(pipeline, "COPY", options, List.wrap(source) ++ [destination])
  end

  @doc """
  Adds a [`ENTRYPOINT`](https://docs.docker.com/reference/dockerfile/#entrypoint) instruction.
  """
  @spec entrypoint(t(), command :: String.t() | [String.t()]) :: t()
  def entrypoint(%__MODULE__{} = pipeline, command) do
    append_instruction(pipeline, "ENTRYPOINT", [], shell_or_exec_form(command))
  end

  @doc """
  Adds a [`VOLUME`](https://docs.docker.com/reference/dockerfile/#volume) instruction.
  """
  @spec volume(t(), volume :: String.t() | [String.t(), ...]) :: t()
  def volume(%__MODULE__{} = pipeline, volume) do
    append_instruction(pipeline, "VOLUME", [], shell_or_exec_form(volume))
  end

  @doc """
  Adds a [`USER`](https://docs.docker.com/reference/dockerfile/#user) instruction.
  """
  @spec user(t(), user :: String.t()) :: t()
  def user(%__MODULE__{} = pipeline, user) do
    append_instruction(pipeline, "USER", [], [user])
  end

  @doc """
  Adds a [`WORKDIR`](https://docs.docker.com/reference/dockerfile/#workdir) instruction.
  """
  @spec workdir(t(), workdir :: String.t()) :: t()
  def workdir(%__MODULE__{} = pipeline, workdir) do
    append_instruction(pipeline, "WORKDIR", [], [workdir])
  end

  @doc """
  Adds a [`ARG`](https://docs.docker.com/reference/dockerfile/#arg) instruction in the global scope.

  ## Options

  - `description` - optional description of the argument
  """
  @spec global_arg(t(), name :: String.t() | atom(), default_value :: nil | String.t(), [{:description, String.t()}]) ::
          t()
  def global_arg(%__MODULE__{} = pipeline, name, default_value \\ nil, opts \\ []) do
    opts = Keyword.validate!(opts, description: nil)

    args = [{"ARG", [], arg_iargs(name, default_value)} | pipeline.args]
    args_ = Map.put(pipeline.args_, name, %{default: default_value, description: opts[:description]})

    %__MODULE__{pipeline | args: args, args_: args_}
  end

  @doc """
  Adds a [`ARG`](https://docs.docker.com/reference/dockerfile/#arg) instruction in a stage scope.

  ## Options

  - `description` - optional description of the argument
  """
  @spec arg(t(), name :: String.t() | atom(), default_value :: nil | String.t(), [{:description, String.t()}]) :: t()
  def arg(%__MODULE__{} = pipeline, name, default_value \\ nil, opts \\ []) do
    opts = Keyword.validate!(opts, description: nil)

    pipeline = append_instruction(pipeline, "ARG", [], arg_iargs(name, default_value))

    {_, pipeline} =
      get_and_update_in(
        pipeline,
        [Access.key!(:stages), Access.at!(0), Access.key!(:args_)],
        &{&1, Map.put(&1, name, %{default: default_value, description: opts[:description]})}
      )

    pipeline
  end

  @doc """
  Adds a [`STOPSIGNAL`](https://docs.docker.com/reference/dockerfile/#stopsignal) instruction.
  """
  @spec stopsignal(t(), name :: String.t()) :: t()
  def stopsignal(%__MODULE__{} = pipeline, signal) do
    append_instruction(pipeline, "STOPSIGNAL", [], [signal])
  end

  @doc """
  Adds a [`SHELL`](https://docs.docker.com/reference/dockerfile/#shell) instruction.
  """
  @spec shell(t(), command :: [String.t(), ...]) :: t()
  def shell(%__MODULE__{} = pipeline, command) do
    append_instruction(pipeline, "SHELL", [], shell_or_exec_form(command))
  end

  @doc """
  Adds a [`HEALTHCHECK`](https://docs.docker.com/reference/dockerfile/#healthcheck) instruction.
  """
  @spec healthcheck(t(), command :: nil | String.t() | [String.t(), ...], options :: options()) ::
          t()
  def healthcheck(%__MODULE__{} = pipeline, command, options \\ []) do
    if command == nil do
      append_instruction(pipeline, "HEALTHCHECK", [], ["NONE"])
    else
      command = shell_or_exec_form(command)
      append_instruction(pipeline, "HEALTHCHECK", options, ["CMD" | command])
    end
  end

  @doc """
  A basic [Here-documents](https://docs.docker.com/reference/dockerfile/#here-documents) string sigil.

  It expands to:

  ```
  <<EOT
  ... your string here ...
  EOT
  ```

  Example:

  ```
  run(pipeline, ~h\"\"\"
    if [ "$X" == "x" ]; then
      echo "x!"
    fi
  \"\"\")
  ```

  For more heredoc advance feature simply encode the heredoc yourself.
  """
  @spec sigil_h(str :: String.t(), opts :: Keyword.t()) :: String.t()
  def sigil_h(str, _opts) do
    "<<EOT\n#{str}\nEOT"
  end

  @doc false
  @spec append_instruction(t(), command(), options(), iargs()) :: t()
  def append_instruction(pipeline, command, options \\ [], iargs)

  def append_instruction(%__MODULE__{stages: []}, _, _, _), do: raise_no_stage()

  def append_instruction(
        %__MODULE__{stages: [stage | rest_stages]} = pipeline,
        command,
        options,
        iargs
      ) do
    stage = %{stage | instructions: [{command, options, iargs} | stage.instructions]}
    %__MODULE__{pipeline | stages: [stage | rest_stages]}
  end

  @doc """
  Converts the pipeline into a multistage Dockerfile string representation.
  """
  @spec dump(t()) :: String.t()
  def dump(%__MODULE__{args: args, stages: stages, directives: directives}) do
    parser_directives_string =
      Enum.map_join(directives, "\n", &serialize_parser_directive/1)

    global_args_string =
      args
      |> Enum.reverse()
      |> Enum.map_join("\n", &serialize_instruction/1)

    stages_string =
      stages
      |> Enum.reverse()
      |> Enum.map_join("\n\n", &serialize_stage/1)

    [parser_directives_string, global_args_string, stages_string]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("\n")
  end

  @spec arg_iargs(String.t() | atom(), nil | String.t()) :: iargs()
  defp arg_iargs(name, nil), do: [to_string(name)]
  defp arg_iargs(name, default_value), do: ["#{name}=#{inspect(default_value)}"]

  @spec raise_no_stage :: no_return()
  defp raise_no_stage do
    raise("No stage defined. Use `stage/3` to start a stage first.")
  end

  @spec shell_or_exec_form(String.t() | [String.t()]) :: iargs()
  defp shell_or_exec_form(command) do
    case command do
      command when is_list(command) ->
        ["[#{Enum.map_join(command, ", ", &inspect/1)}]"]

      command ->
        [command]
    end
  end

  @spec serialize_parser_directive(String.t()) :: String.t()
  defp serialize_parser_directive(directive) do
    "# #{directive}"
  end

  @spec serialize_stage(Stage.t()) :: String.t()
  defp serialize_stage(%Stage{instructions: instructions}) do
    instructions
    |> Enum.reverse()
    |> Enum.map_join("\n", &serialize_instruction/1)
  end

  @spec serialize_instruction(instruction()) :: String.t()
  defp serialize_instruction({command, options, iargs}) do
    options_str = Enum.map_join(options, " ", fn {key, value} -> "--#{key}=#{inspect(value)}" end)
    args_str = Enum.join(iargs, " ")

    [command, options_str, args_str]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(" ")
  end
end

defmodule Pix.Pipeline.SDK.Extra do
  @moduledoc """
  Convenience helpers built on top of `Pix.Pipeline.SDK`.

  These functions emit common Dockerfile patterns (e.g. argument validation)
  so pipeline authors don't have to hand-write them.
  """

  import Pix.Pipeline.SDK

  @doc """
  Assert ARG `arg` is non-empty.

  The assertion is implemented with a `RUN` instruction: `test -n "${MY_REQUIRED_ARG}"`.
  """
  @spec assert_required_arg(Pix.Pipeline.SDK.t(), arg :: String.t() | atom()) :: Pix.Pipeline.SDK.t()
  def assert_required_arg(pipeline, arg) do
    run(pipeline, ~h"""
      test -n "${#{arg}}" || (echo "ERROR: '#{arg}' is required" && exit 1)
    """)
  end
end
