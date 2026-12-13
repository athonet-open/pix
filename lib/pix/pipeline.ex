defmodule Pix.Pipeline do
  @moduledoc false

  @type run_cli_opts :: [
          {:arg, String.t()}
          | {:no_cache_filter, String.t()}
          | {:no_cache, boolean()}
          | {:output, boolean()}
          | {:progress, String.t()}
          | {:save, String.t()}
          | {:secret, String.t()}
          | {:ssh, String.t()}
          | {:tag, String.t()}
          | {:target, String.t()}
        ]

  @type shell_cli_opts :: [
          {:arg, String.t()}
          | {:host, boolean()}
          | {:secret, String.t()}
          | {:ssh, String.t()}
          | {:target, String.t()}
        ]

  @typedoc """
  The run spec of a pipeline: what `pix run PIPELINE` gives to BuildKit.

  - `dockerfile` - the Dockerfile of the default targets, as `pix run` builds it.
  - `build_args` - the build args that the Dockerfile declares (in the global scope or in any
    stage), with the values that `pix run` passes: the default args, the built-in variables and
    the values of `--arg`. The build args that BuildKit uses without a declaration (the proxy
    args, `SOURCE_DATE_EPOCH` and `BUILDKIT_*`) are included when `pix run` passes them.
  - `platform` - the platform of the build, e.g. `linux/amd64`.
  - `dockerignore` - the dockerignore patterns of the pipeline definition, as pix writes them.
  - `source` - the pipeline source, see `t:run_spec_source/0`.
  """
  @type run_spec() :: %{
          dockerfile: String.t(),
          build_args: Pix.Config.args(),
          platform: String.t(),
          dockerignore: [String.t()],
          source: run_spec_source()
        }

  @typedoc """
  The pipeline source of a run spec: the `from:` map of `.pix.exs`, as written. A git source also
  has `commit`, the commit of the checkout that the build uses.
  """
  @type run_spec_source() ::
          Pix.Config.path_source()
          | %{
              :git => String.t(),
              :ref => String.t(),
              :commit => String.t(),
              optional(:sub_dir) => Path.t()
            }

  def output_dir, do: ".pipeline/output"

  @doc """
  Returns the default value and the description of an arg as one string, or `nil` if the arg has neither.
  """
  @spec arg_summary(%{default: nil | String.t(), description: nil | String.t()}) :: nil | String.t()
  def arg_summary(%{default: default, description: description}) do
    default = if default != nil, do: inspect(default)

    case Enum.reject([default, description], &is_nil/1) do
      [] -> nil
      parts -> Enum.join(parts, " — ")
    end
  end

  @spec build(Pix.Config.pipeline(), cli_args :: [String.t()]) :: Pix.Pipeline.SDK.t()
  def build(pipeline, cli_args \\ []) do
    input = %Pix.Pipeline.Spec.Input{args: args(pipeline, cli_args)}
    pipeline.definition_mod.pipeline_spec(input)
  end

  @spec args(Pix.Config.pipeline(), cli_args :: [String.t()]) :: Pix.Config.args()
  def args(%{default_args: default_args, source: source}, cli_args \\ []) do
    builtins = Map.delete(pipeline_builtins_var("", source), "PIX_PIPELINE_TARGET")
    resolve_args(default_args, builtins, cli_args)
  end

  # The --arg values take precedence over the built-in variables, the built-in variables over the default args.
  @spec resolve_args(Pix.Config.args(), Pix.Config.args(), cli_args :: [String.t()]) :: Pix.Config.args()
  defp resolve_args(default_args, builtins, cli_args) do
    default_args
    |> Map.merge(builtins)
    |> Map.merge(parse_cli_args(cli_args))
  end

  @spec parse_cli_args([String.t()]) :: Pix.Config.args()
  defp parse_cli_args(cli_args) do
    cli_args
    |> Enum.map(&String.split(&1, "=", parts: 2))
    |> Enum.flat_map(fn
      [name, value] ->
        [{name, value}]

      [name] ->
        case System.fetch_env(name) do
          {:ok, value} -> [{name, value}]
          :error -> []
        end
    end)
    |> Map.new()
  end

  # Build args that BuildKit uses without an ARG instruction in the Dockerfile.
  @predefined_build_args ~w(
    HTTP_PROXY http_proxy HTTPS_PROXY https_proxy FTP_PROXY ftp_proxy NO_PROXY no_proxy ALL_PROXY all_proxy
    SOURCE_DATE_EPOCH
  )

  @spec run_spec(Pix.Config.pipeline(), run_cli_opts()) :: run_spec()
  def run_spec(pipeline, cli_opts), do: prepare_run(pipeline, cli_opts).run_spec

  @spec run(Pix.Config.pipeline(), run_cli_opts()) :: :ok
  def run(pipeline, cli_opts) do
    %{run_spec: run_spec, definition: definition, targets: targets, pipeline_target: pipeline_target} =
      prepare_run(pipeline, cli_opts)

    dockerfile_path = write_pipeline_files(run_spec.dockerfile, definition.dockerignore)

    build_opts = run_build_options(cli_opts, definition, pipeline_target, run_spec, pipeline.context_dir)

    with_docker_access(definition, targets, fn access_opts, envs ->
      execute_run(build_opts ++ access_opts, envs, dockerfile_path, cli_opts, targets)
    end)
  end

  # Calls `fun` with the build options and the environment of the builds of `targets`: with the Docker
  # access proxy when a stage that they build has Docker access.
  @spec with_docker_access(Pix.Pipeline.SDK.t(), [String.t()], (Pix.Docker.opts(), Pix.Docker.envs() -> :ok)) :: :ok
  defp with_docker_access(definition, targets, fun) do
    case docker_access_stages(definition, targets) do
      [] -> fun.([], [])
      stages -> Pix.DockerAccess.with_proxy(stages, fun)
    end
  end

  @spec execute_run(Pix.Docker.opts(), Pix.Docker.envs(), Path.t(), run_cli_opts(), [String.t()]) :: :ok
  defp execute_run(build_opts, envs, dockerfile_path, cli_opts, targets) do
    execute_run_build(build_opts, envs, dockerfile_path, cli_opts, targets)

    if Keyword.has_key?(cli_opts, :save) do
      execute_save(build_opts, envs, dockerfile_path, cli_opts)
    end

    if Keyword.has_key?(cli_opts, :tag) do
      execute_tag(build_opts, envs, dockerfile_path, cli_opts)
    end

    :ok
  end

  # The stages with Docker access that the build of `targets` runs: the targets and the stages they depend on.
  @spec docker_access_stages(Pix.Pipeline.SDK.t(), [String.t()]) :: [String.t()]
  defp docker_access_stages(definition, targets) do
    parents =
      definition |> Pix.Pipeline.Graph.get() |> Pix.Pipeline.Graph.edges() |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))

    built = ancestors(targets, parents, MapSet.new())

    for %{stage: stage, docker_access: true} <- Enum.reverse(definition.stages), stage in built, do: stage
  end

  @spec ancestors([String.t()], %{String.t() => [String.t()]}, MapSet.t(String.t())) :: MapSet.t(String.t())
  defp ancestors([], _parents, seen), do: seen

  defp ancestors([node | rest], parents, seen) do
    if node in seen do
      ancestors(rest, parents, seen)
    else
      ancestors(Map.get(parents, node, []) ++ rest, parents, MapSet.put(seen, node))
    end
  end

  @spec prepare_run(Pix.Config.pipeline(), run_cli_opts()) :: %{
          run_spec: run_spec(),
          definition: Pix.Pipeline.SDK.t(),
          targets: [String.t()],
          pipeline_target: String.t()
        }
  defp prepare_run(pipeline, cli_opts) do
    %{source: source, default_targets: default_targets, default_args: default_args} = pipeline

    cli_args = for {:arg, arg} <- cli_opts, do: arg
    definition = build(pipeline, cli_args)

    targets = resolve_run_targets(definition, default_targets, cli_opts)
    validate_run_targets!(definition, targets)
    pipeline_target = "#{definition.name}.pipeline"

    declared = declared_build_args(definition)

    build_args =
      default_args
      |> resolve_args(pipeline_builtins_var(pipeline_target, source), cli_args)
      |> Map.filter(fn {name, _value} -> MapSet.member?(declared, name) or predefined_build_arg?(name) end)

    run_spec = %{
      dockerfile: build_run_pipeline_dockerfile(definition, pipeline_target, targets),
      build_args: build_args,
      platform: "linux/#{Pix.Env.arch()}",
      dockerignore: definition.dockerignore,
      source: run_spec_source(pipeline)
    }

    %{run_spec: run_spec, definition: definition, targets: targets, pipeline_target: pipeline_target}
  end

  # The URI and the ref of a git source do not identify its content: the commit of the checkout does.
  @spec run_spec_source(Pix.Config.pipeline()) :: run_spec_source()
  defp run_spec_source(%{source: %{git: _} = source, context_dir: context_dir}) do
    {commit, 0} = System.cmd("git", ["rev-parse", "HEAD"], cd: context_dir)
    Map.put(source, :commit, String.trim(commit))
  end

  defp run_spec_source(%{source: source}), do: source

  @spec declared_build_args(Pix.Pipeline.SDK.t()) :: MapSet.t(String.t())
  defp declared_build_args(definition) do
    for args <- [definition.args_ | Enum.map(definition.stages, & &1.args_)],
        name <- Map.keys(args),
        into: MapSet.new(),
        do: to_string(name)
  end

  @spec predefined_build_arg?(String.t()) :: boolean()
  defp predefined_build_arg?(name), do: name in @predefined_build_args or String.starts_with?(name, "BUILDKIT_")

  @spec shell(Pix.Config.pipeline_name(), Pix.Config.pipeline(), shell_cli_opts(), [String.t()]) :: :ok
  def shell(pipeline_name, pipeline, cli_opts, cmd_args) do
    %{
      source: source,
      default_args: default_args,
      context_dir: context_dir,
      definition_mod: definition_mod
    } = pipeline

    cli_args = for {:arg, arg} <- cli_opts, do: arg
    definition = build(pipeline, cli_args)
    validate_shell_capability!(definition_mod, pipeline_name)

    shell_from_target = Keyword.get(cli_opts, :target, :default)
    validate_shell_target!(pipeline_name, definition, shell_from_target)

    shell_target = "#{definition.name}.shell"
    shell_docker_image = shell_docker_image(pipeline_name)

    # Build shell image
    definition = definition_mod.shell(definition, shell_target, shell_from_target)
    dockerfile_path = write_pipeline_files(Pix.Pipeline.SDK.dump(definition), definition.dockerignore)

    build_opts =
      shell_build_options(
        cli_opts,
        shell_target,
        shell_docker_image,
        source,
        context_dir,
        default_args,
        dockerfile_path
      )

    with_docker_access(definition, [shell_target], fn access_opts, envs ->
      execute_shell_build(build_opts ++ access_opts, envs, shell_target, cli_opts)
    end)

    # Enter the shell
    enter_shell(shell_docker_image, shell_target, source, cli_opts, cmd_args)

    :ok
  end

  @spec resolve_run_targets(Pix.Pipeline.SDK.t(), [String.t()], run_cli_opts()) :: [String.t()]
  defp resolve_run_targets(definition, default_targets, cli_opts) do
    case {cli_opts[:target], default_targets} do
      {nil, []} ->
        raise Pix.Error,
              "The pipeline has no default targets, select a target with --target\n" <>
                "Available run targets #{inspect(definition_targets(definition, :public))}\n"

      {nil, default_targets} ->
        default_targets

      {target, _} ->
        [target]
    end
  end

  @spec validate_run_targets!(Pix.Pipeline.SDK.t(), [String.t()]) :: :ok
  defp validate_run_targets!(definition, targets) do
    known_public_targets = definition_targets(definition, :public)

    for target <- targets do
      if target not in known_public_targets do
        raise Pix.Error,
              "Unknown target #{inspect(target)}\n" <> "Available run targets #{inspect(known_public_targets)}\n"
      end
    end

    :ok
  end

  @spec build_run_pipeline_dockerfile(Pix.Pipeline.SDK.t(), String.t(), [String.t()]) :: String.t()
  defp build_run_pipeline_dockerfile(definition, pipeline_target, targets) do
    definition = Pix.Pipeline.SDK.stage(definition, pipeline_target, from: "scratch", private: true)

    definition =
      for target_id <- targets,
          stage = Enum.find(definition.stages, &(&1.stage == target_id)),
          outputs = if(stage.outputs == [], do: [nil], else: stage.outputs),
          output <- outputs,
          reduce: definition do
        definition ->
          if output do
            Pix.Pipeline.SDK.copy(definition, output, "/#{Path.basename(output)}", from: target_id)
          else
            Pix.Pipeline.SDK.copy(definition, "/pix.nothing*", "/", from: target_id)
          end
      end

    Pix.Pipeline.SDK.dump(definition)
  end

  @spec write_pipeline_files(String.t(), [String.t()]) :: Path.t()
  defp write_pipeline_files(dockerfile_content, dockerignore) do
    dockerfile_path = Path.join([System.tmp_dir!(), Pix.Helper.uuid()]) <> ".Dockerfile"
    File.write!(dockerfile_path, dockerfile_content)

    File.write!("#{dockerfile_path}.dockerignore", Enum.join(dockerignore, "\n"))

    dockerfile_path
  end

  @spec run_build_options(run_cli_opts(), Pix.Pipeline.SDK.t(), String.t(), run_spec(), Path.t()) ::
          Pix.Docker.opts()
  defp run_build_options(cli_opts, definition, pipeline_target, run_spec, context_dir) do
    no_cache_filter_opts =
      for(%{cache: false, stage: stage} <- definition.stages, do: {:no_cache_filter, stage}) ++
        for {:no_cache_filter, filter} <- cli_opts, do: {:no_cache_filter, filter}

    secret_opts = for {:secret, secret} <- cli_opts, do: {:secret, secret}

    base_opts = [
      target: pipeline_target,
      progress: Keyword.get(cli_opts, :progress, "auto"),
      platform: run_spec.platform,
      build_context: "#{Pix.Pipeline.SDK.pipeline_ctx()}=#{context_dir}"
    ]

    cli_args = for {:arg, arg} <- cli_opts, do: arg
    from_env = build_args_from_env(cli_args)

    build_arg_opts =
      for {name, value} <- Enum.sort(run_spec.build_args) do
        if MapSet.member?(from_env, name), do: {:build_arg, name}, else: {:build_arg, "#{name}=#{value}"}
      end

    base_opts
    |> add_run_output_option(cli_opts)
    |> add_run_cache_options(cli_opts, no_cache_filter_opts)
    |> add_run_secret_options(secret_opts)
    |> Kernel.++(build_arg_opts)
  end

  # The names of the `--arg NAME` values that take their value from the environment. Docker reads
  # the value from its own environment, so the value is not on its command line.
  @spec build_args_from_env(cli_args :: [String.t()]) :: MapSet.t(String.t())
  defp build_args_from_env(cli_args) do
    for arg <- cli_args, reduce: MapSet.new() do
      from_env ->
        case String.split(arg, "=", parts: 2) do
          [name, _value] -> MapSet.delete(from_env, name)
          [name] -> put_if_env_set(from_env, name)
        end
    end
  end

  @spec put_if_env_set(MapSet.t(String.t()), String.t()) :: MapSet.t(String.t())
  defp put_if_env_set(names, name), do: if(System.get_env(name), do: MapSet.put(names, name), else: names)

  @spec add_run_output_option(Pix.Docker.opts(), run_cli_opts()) :: Pix.Docker.opts()
  defp add_run_output_option(opts, cli_opts) do
    if cli_opts[:output] do
      File.rm_rf!(output_dir())
      opts ++ [output: "type=local,dest=#{output_dir()}"]
    else
      opts
    end
  end

  @spec add_run_tag_option(Pix.Docker.opts(), run_cli_opts()) :: Pix.Docker.opts()
  defp add_run_tag_option(opts, cli_opts) do
    if cli_opts[:tag], do: opts ++ [:load, tag: cli_opts[:tag]], else: opts
  end

  @spec add_run_cache_options(Pix.Docker.opts(), run_cli_opts(), Pix.Docker.opts()) :: Pix.Docker.opts()
  defp add_run_cache_options(opts, cli_opts, no_cache_filter_opts) do
    if cli_opts[:no_cache], do: opts ++ [:no_cache], else: opts ++ no_cache_filter_opts
  end

  @spec add_run_secret_options(Pix.Docker.opts(), run_cli_opts()) :: Pix.Docker.opts()
  defp add_run_secret_options(opts, secret_opts), do: opts ++ secret_opts

  @spec execute_run_build(Pix.Docker.opts(), Pix.Docker.envs(), Path.t(), run_cli_opts(), [String.t()]) :: :ok
  defp execute_run_build(build_opts, envs, dockerfile_path, cli_opts, targets) do
    Pix.Report.info("\nRunning pipeline (targets: #{inspect(targets)})\n\n")

    build_opts = build_opts ++ [file: dockerfile_path]
    ssh_opts = Keyword.get_values(cli_opts, :ssh)

    Pix.Docker.build(ssh_opts, build_opts, ".", envs) |> raise_on_error()

    if cli_opts[:output] do
      Pix.Report.info("\nExported pipeline outputs to #{output_dir()}:\n")
      for f <- File.ls!(output_dir()), do: Pix.Report.info("- #{Path.join(output_dir(), f)}\n")
    end

    :ok
  end

  @spec execute_tag(Pix.Docker.opts(), Pix.Docker.envs(), Path.t(), run_cli_opts()) :: :ok
  defp execute_tag(build_opts, envs, dockerfile_path, cli_opts) do
    Pix.Report.info("\nTagging pipeline target #{inspect(cli_opts[:target])} as #{inspect(cli_opts[:tag])}\n\n")

    build_opts = Enum.reject(build_opts, &run_only_option?/1)
    build_opts = build_opts ++ [target: cli_opts[:target], file: dockerfile_path]
    build_opts = add_run_tag_option(build_opts, cli_opts)

    ssh_opts = Keyword.get_values(cli_opts, :ssh)

    Pix.Docker.build(ssh_opts, build_opts, ".", envs) |> raise_on_error()

    :ok
  end

  # The options of the pipeline run that the build of the selected target for --tag or --save does not use.
  @spec run_only_option?(Keyword.key() | {Keyword.key(), Keyword.value()}) :: boolean()
  defp run_only_option?(opt),
    do: match?(:no_cache, opt) or match?({:no_cache_filter, _}, opt) or match?({:target, _}, opt)

  @spec execute_save(Pix.Docker.opts(), Pix.Docker.envs(), Path.t(), run_cli_opts()) :: :ok
  defp execute_save(build_opts, envs, dockerfile_path, cli_opts) do
    save_path = Path.expand(cli_opts[:save])

    {dest_path, compress?} =
      if String.ends_with?(save_path, ".gz") do
        {Path.rootname(save_path), true}
      else
        {save_path, false}
      end

    Pix.Report.info(
      "\nSaving pipeline target #{inspect(cli_opts[:target])} as #{inspect(cli_opts[:tag])} to #{save_path}\n\n"
    )

    build_opts = Enum.reject(build_opts, &run_only_option?/1)

    build_opts =
      build_opts ++
        [
          target: cli_opts[:target],
          file: dockerfile_path,
          tag: cli_opts[:tag],
          output: "type=docker,dest=#{dest_path}"
        ]

    ssh_opts = Keyword.get_values(cli_opts, :ssh)

    Pix.Docker.build(ssh_opts, build_opts, ".", envs) |> raise_on_error()

    if compress? do
      Pix.Report.info("\nCompressing #{dest_path} ...\n")

      _compressed =
        dest_path
        |> File.stream!(65_536)
        |> Enum.into(File.stream!(save_path, [:compressed]))

      File.rm!(dest_path)
    end

    Pix.Report.info("\nSaved image to #{save_path}\n")

    :ok
  end

  @spec validate_shell_capability!(module(), Pix.Config.pipeline_name()) :: :ok
  defp validate_shell_capability!(definition_mod, pipeline_name) do
    unless function_exported?(definition_mod, :shell, 3) do
      raise Pix.Error, "Pipeline #{pipeline_name} does not provide a shell\n"
    end

    :ok
  end

  @spec validate_shell_target!(Pix.Config.pipeline_name(), Pix.Pipeline.SDK.t(), :default | String.t()) :: :ok
  defp validate_shell_target!(pipeline_name, definition, shell_from_target) do
    known_targets = definition_targets(definition, :all)

    if shell_from_target not in [:default | known_targets] do
      raise Pix.Error,
            "Pipeline #{pipeline_name} does not define a #{shell_from_target} target\n" <>
              "Available shell targets #{inspect(known_targets)}\n"
    end

    :ok
  end

  @spec shell_build_options(shell_cli_opts(), String.t(), String.t(), Pix.Config.source(), Path.t(), map(), Path.t()) ::
          Pix.Docker.opts()
  defp shell_build_options(
         cli_opts,
         shell_target,
         shell_docker_image,
         source,
         context_dir,
         default_args,
         dockerfile_path
       ) do
    cli_args = for {:arg, arg} <- cli_opts, do: arg
    secret_opts = for {:secret, secret} <- cli_opts, do: {:secret, secret}

    [
      :load,
      target: shell_target,
      file: dockerfile_path,
      build_context: "#{Pix.Pipeline.SDK.pipeline_ctx()}=#{context_dir}",
      platform: "linux/#{Pix.Env.arch()}",
      tag: shell_docker_image
    ]
    |> add_run_secret_options(secret_opts)
    |> Kernel.++(pipeline_build_args(shell_target, source, default_args, cli_args))
  end

  @spec shell_run_options(String.t(), Pix.Config.source(), shell_cli_opts(), [String.t()]) :: Pix.Docker.opts()
  defp shell_run_options(shell_target, source, cli_opts, cmd_args) do
    base_opts = [:rm, :interactive]
    one_off? = cmd_args != []
    tty_opts = if Pix.Env.ci?() or one_off?, do: [], else: [:tty]

    host_opts =
      if cli_opts[:host] do
        [network: "host", volume: "#{File.cwd!()}:#{File.cwd!()}", workdir: File.cwd!()]
      else
        []
      end

    base_opts ++ tty_opts ++ host_opts ++ pipeline_envs(shell_target, source)
  end

  @spec execute_shell_build(Pix.Docker.opts(), Pix.Docker.envs(), String.t(), shell_cli_opts()) :: :ok
  defp execute_shell_build(build_opts, envs, shell_target, cli_opts) do
    Pix.Report.info("\nBuilding pipeline (target=#{shell_target})\n\n")

    ssh_opts = Keyword.get_values(cli_opts, :ssh)

    Pix.Docker.build(ssh_opts, build_opts, ".", envs)
    |> raise_on_error()

    :ok
  end

  @spec shell_docker_image(Pix.Config.pipeline_name()) :: String.t()
  defp shell_docker_image(pipeline_name) do
    project = docker_repo_component(Pix.Env.git_project_name())
    pipeline = docker_repo_component(pipeline_name)

    "pix/#{project}/#{pipeline}/shell"
  end

  @spec docker_repo_component(String.t()) :: String.t()
  defp docker_repo_component(name) do
    name
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/, "-")
    |> String.trim("-")
  end

  @spec enter_shell(String.t(), String.t(), Pix.Config.source(), shell_cli_opts(), [String.t()]) :: :ok
  defp enter_shell(shell_docker_image, shell_target, source, cli_opts, cmd_args) do
    Pix.Report.info("\nEntering shell\n")

    opts = shell_run_options(shell_target, source, cli_opts, cmd_args)
    ssh_opts = Keyword.get_values(cli_opts, :ssh)

    shell_docker_image
    |> Pix.Docker.run(ssh_opts, opts, cmd_args)
    |> raise_on_error()

    :ok
  end

  @spec definition_targets(Pix.Pipeline.SDK.t(), visibility :: :all | :public) :: [String.t()]
  defp definition_targets(definition, visibility) do
    filter_stage =
      case visibility do
        :all -> Access.all()
        :public -> Access.filter(&(not &1.private))
      end

    get_in(definition, [Access.key!(:stages), filter_stage, Access.key!(:stage)])
  end

  @spec pipeline_envs(target :: String.t(), Pix.Config.source()) :: Pix.Docker.opts()
  defp pipeline_envs(target, source) do
    builtin_envs = pipeline_builtins_var(target, source)

    for {env_k, env_v} <- builtin_envs do
      {:env, "#{env_k}=#{env_v}"}
    end
  end

  @spec pipeline_build_args(target :: String.t(), Pix.Config.source(), Pix.Config.args(), cli_args :: [String.t()]) ::
          Pix.Docker.opts()
  defp pipeline_build_args(target, source, default_args, cli_args) do
    default_args = Map.merge(default_args, pipeline_builtins_var(target, source))

    build_args = for {arg_k, arg_v} <- default_args, do: {:build_arg, "#{arg_k}=#{arg_v}"}
    cli_build_args = for arg <- cli_args, do: {:build_arg, arg}

    build_args ++ cli_build_args
  end

  @spec pipeline_builtins_var(target :: String.t(), Pix.Config.source()) :: Pix.Config.args()
  defp pipeline_builtins_var(target, source) do
    base = Map.put(host_builtins_var(), "PIX_PIPELINE_TARGET", target)

    from_vars =
      case source do
        %{path: path} ->
          %{
            "PIX_PIPELINE_FROM_PATH" => path,
            "PIX_PIPELINE_FROM_SUB_DIR" => Map.get(source, :sub_dir, "")
          }

        %{git: repo} ->
          %{
            "PIX_PIPELINE_FROM_GIT_REPO" => repo,
            "PIX_PIPELINE_FROM_GIT_REF" => Map.get(source, :ref, ""),
            "PIX_PIPELINE_FROM_GIT_SUB_DIR" => Map.get(source, :sub_dir, "")
          }
      end

    Map.merge(base, from_vars)
  end

  # The host values are the same for every pipeline that a pix command builds: they are computed once.
  @spec host_builtins_var() :: Pix.Config.args()
  defp host_builtins_var do
    key = {__MODULE__, :host_builtins_var}

    with nil <- :persistent_term.get(key, nil) do
      vars = %{
        "PIX_PROJECT_NAME" => Pix.Env.git_project_name(),
        "PIX_COMMIT_SHA" => Pix.Env.git_commit_sha(),
        "PIX_HOST_OS" => Pix.Env.os(),
        "PIX_HOST_USERID" => Pix.Env.userid(),
        "PIX_HOST_GROUPID" => Pix.Env.groupid()
      }

      :persistent_term.put(key, vars)
      vars
    end
  end

  @spec raise_on_error(non_neg_integer()) :: :ok
  defp raise_on_error(0), do: :ok
  defp raise_on_error(status), do: raise(Pix.Error, exit_status: status)
end
