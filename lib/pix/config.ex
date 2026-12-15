defmodule Pix.Config do
  @moduledoc """
  Types used across Pix project and pipeline configuration.

  The main user-facing type is `t:pix_exs/0` — the shape returned by
  `c:Pix.Project.project/0` in your `.pix.exs` file.
  """

  @typedoc false
  @type t() :: %{
          pipelines: %{
            pipeline_name() => pipeline()
          }
        }

  @typedoc false
  @type pipeline() :: %{
          source: source(),
          default_args: args(),
          default_targets: [String.t()],
          context_dir: Path.t(),
          definition_mod: module()
        }

  @typedoc "Raw project configuration as declared in `.pix.exs`."
  @type pix_exs() :: %{
          pipelines: %{
            pipeline_name() => pix_exs_pipeline()
          }
        }

  @typedoc "Raw pipeline as declared in `.pix.exs` before resolution."
  @type pix_exs_pipeline() :: %{
          :from => path_source() | git_source(),
          optional(:default_args) => %{String.t() => String.t() | number() | boolean()},
          optional(:default_targets) => [String.t()]
        }

  @typedoc "User-chosen name that identifies a pipeline within a project."
  @type pipeline_name :: String.t()

  @typedoc "Target CPU architecture or `:noarch`."
  @type arch() :: :noarch | supported_arch()

  @typedoc "CPU architectures supported by Pix."
  @type supported_arch() :: :amd64 | :arm64

  @typedoc "Pipeline source — either a local path or a git repository."
  @type source() :: path_source() | git_source()

  @typedoc "Local filesystem pipeline source. `:sub_dir` narrows to a subdirectory containing `pipeline.exs`."
  @type path_source() :: %{
          :path => Path.t(),
          optional(:sub_dir) => Path.t()
        }

  @typedoc "Git-hosted pipeline source. `:ref` selects a branch/tag/commit, `:sub_dir` narrows to a subdirectory."
  @type git_source() :: %{
          :git => String.t(),
          :ref => String.t(),
          optional(:sub_dir) => Path.t()
        }

  @typedoc "Pipeline build arguments as key-value pairs."
  @type args() :: %{String.t() => String.t()}

  @doc false
  @spec get :: t() | nil
  def get do
    pix_exs_path = ".pix.exs"

    if File.regular?(pix_exs_path) do
      mod = Pix.Helper.compile_file(pix_exs_path)
      pix_exs = validate_pix_exs(mod.project())

      Pix.Report.internal("Loaded project manifest\n")

      require_pipelines(pix_exs)
    end
  end

  @doc false
  @spec pipeline!(t(), pipeline_name()) :: pipeline()
  def pipeline!(config, pipeline_name) do
    case config.pipelines do
      %{^pipeline_name => pipeline} ->
        pipeline

      pipelines ->
        raise Pix.Error,
              "Unknown pipeline #{inspect(pipeline_name)}\n" <>
                "Available pipelines #{inspect(pipelines |> Map.keys() |> Enum.sort())}\n"
    end
  end

  @doc false
  @spec checkout_base_dir() :: Path.t()
  def checkout_base_dir, do: Path.join(".pipeline", "checkout")

  @doc false
  @spec pipeline_checkout_dir(repo :: String.t(), ref :: String.t()) :: Path.t()
  def pipeline_checkout_dir(repo, ref) do
    Path.join([checkout_base_dir(), repo, ref])
  end

  @spec validate_pix_exs(term()) :: pix_exs()
  defp validate_pix_exs(pix_exs) do
    case Pix.Config.Validator.errors(pix_exs) do
      [] ->
        pix_exs

      errors ->
        raise Pix.Error, "Invalid project manifest .pix.exs:\n" <> Enum.map_join(errors, &"  - #{&1}\n")
    end
  end

  @spec require_pipelines(pix_exs()) :: t()
  defp require_pipelines(pix_exs) do
    # First fetch all git pipelines in parallel
    pix_exs.pipelines
    |> Stream.filter(&git_source?/1)
    |> Stream.map(&extract_git_info/1)
    |> Stream.uniq()
    |> Task.async_stream(
      &fetch_git_source(&1.uri, &1.ref),
      ordered: false,
      timeout: :infinity
    )
    |> Enum.each(fn
      {:ok, :ok} -> :ok
      {:ok, {:error, err_msg}} -> raise Pix.Error, err_msg
    end)

    # Resolve the pipeline context and the pipeline definition module of each pipeline. Many
    # pipelines share a source: each source is compiled once.
    definitions =
      pix_exs.pipelines
      |> Enum.map(fn {_pipeline_name, pipeline} -> pipeline.from end)
      |> Enum.uniq()
      |> Map.new(&{&1, require_definition(&1)})

    pipelines =
      Map.new(pix_exs.pipelines, fn {pipeline_name, pipeline} ->
        {context_dir, definition_mod} = Map.fetch!(definitions, pipeline.from)

        {pipeline_name,
         %{
           source: pipeline.from,
           default_args:
             Map.new(Map.get(pipeline, :default_args, %{}), fn {name, value} -> {name, to_string(value)} end),
           default_targets: Map.get(pipeline, :default_targets, []),
           context_dir: context_dir,
           definition_mod: definition_mod
         }}
      end)

    %{pipelines: pipelines}
  end

  @spec git_source?({String.t(), map()}) :: boolean()
  defp git_source?({_pipeline_name, %{from: %{git: _}}}), do: true
  defp git_source?(_), do: false

  @spec extract_git_info({String.t(), map()}) :: %{uri: String.t(), ref: String.t()}
  defp extract_git_info({_pipeline_name, %{from: %{git: uri, ref: ref}}}) do
    %{uri: uri, ref: ref}
  end

  # Runs in a task, so it returns the error for the caller to raise
  @spec fetch_git_source(uri :: String.t(), ref :: String.t()) :: :ok | {:error, String.t()}
  defp fetch_git_source(uri, ref) do
    checkout_dir = pipeline_checkout_dir(uri, ref)
    cmd_opts = [stderr_to_stdout: true, cd: checkout_dir]

    if File.dir?(checkout_dir) do
      :ok
    else
      Pix.Report.internal("Fetching git pipeline source #{uri} (#{ref}) ... ")

      File.mkdir_p!(checkout_dir)

      case System.cmd("git", ["clone", "--depth", "1", "--branch", ref, uri, "."], cmd_opts) do
        {_, 0} ->
          Pix.Report.internal("done\n")

        {err_msg, _} ->
          Pix.Report.internal("error\n\n")
          File.rm_rf!(checkout_dir)
          {:error, err_msg}
      end
    end
  end

  @spec require_definition(source()) :: {context_dir :: Path.t(), definition_mod :: Pix.Pipeline.Project.t()}
  defp require_definition(source) do
    context_dir =
      case source do
        %{path: path} -> path
        %{git: uri, ref: ref} -> pipeline_checkout_dir(uri, ref)
      end

    pipeline_exs_dir = Path.join(context_dir, Map.get(source, :sub_dir, ""))
    pipeline_exs_path = Path.join(pipeline_exs_dir, "pipeline.exs")

    if not File.exists?(pipeline_exs_path) do
      raise Pix.Error, "Pipeline definition '#{pipeline_exs_path}' not found in pipeline source #{inspect(source)}\n"
    end

    definition_mod = Pix.Helper.compile_file(pipeline_exs_path)

    {context_dir, definition_mod}
  end
end
