defmodule Pix.Command.Ls do
  @moduledoc false

  @cli_args [verbose: :boolean, hidden: :boolean, format: :string]
  @formats ["text", "json"]

  @spec cmd(Pix.UserSettings.t(), Pix.Config.t(), OptionParser.argv()) :: :ok
  def cmd(user_settings, config, argv) do
    {cli_opts, args} = Pix.Helper.option_parser_parse!(argv, strict: @cli_args)
    cli_opts = Keyword.merge(user_settings.command.ls.cli_opts, cli_opts)
    verbose? = Keyword.get(cli_opts, :verbose, false)
    hidden? = Keyword.get(cli_opts, :hidden, false)
    format = Keyword.get(cli_opts, :format, "text")

    if format not in @formats do
      raise Pix.Error, "Unknown format #{inspect(format)}, available formats #{inspect(@formats)}\n"
    end

    pipelines =
      case args do
        [] ->
          config.pipelines

        [pipeline_name] ->
          %{pipeline_name => Pix.Config.pipeline!(config, pipeline_name)}

        _ ->
          raise Pix.Error, "'ls' command accepts at most one pipeline but got #{inspect(args)}\n"
      end

    case format do
      "text" -> display_pipelines(pipelines, verbose?, hidden?)
      "json" -> IO.puts(Jason.encode!(%{pipelines: json_pipelines(pipelines)}, pretty: true))
    end

    :ok
  end

  # The JSON format always has the details and every stage, private ones included.
  defp json_pipelines(pipelines) do
    for {pipeline_name, pipeline} <- Enum.sort_by(pipelines, &elem(&1, 0)) do
      definition = Pix.Pipeline.build(pipeline)

      %{
        name: pipeline_name,
        description: String.trim(definition.description),
        default_args: pipeline.default_args,
        default_targets: pipeline.default_targets,
        args: json_args(definition.args_),
        stages:
          for stage <- definition.stages do
            %{
              name: stage.stage,
              description: stage.description,
              private: stage.private,
              cache: stage.cache,
              docker_access: stage.docker_access,
              args: json_args(stage.args_),
              outputs: stage.outputs
            }
          end
      }
    end
  end

  defp json_args(args) do
    Map.new(visible_args(args), fn {name, arg} -> {name, %{default: arg.default, description: arg.description}} end)
  end

  defp display_pipelines(pipelines, verbose?, hidden?) do
    IO.puts(IO.ANSI.format([:bright, "\nAvailable pipelines:\n"]))

    pipelines = Enum.sort_by(pipelines, &elem(&1, 0))

    for {pipeline_name, pipeline} <- pipelines do
      display_pipeline_header(pipeline_name)

      if verbose? do
        definition = Pix.Pipeline.build(pipeline)
        display_pipeline_details(pipeline, definition)
        display_pipeline_targets(pipeline, definition, hidden?)
        IO.puts("")
      end
    end
  end

  defp display_pipeline_header(pipeline_name) do
    IO.puts(IO.ANSI.format([:bright, "📦 #{pipeline_name}"]))
    IO.puts(String.duplicate("─", String.length(pipeline_name) + 4))
    IO.puts("")
  end

  defp display_pipeline_details(%{definition_mod: mod, default_args: default_args}, definition) do
    default_args = Map.new(default_args, fn {name, value} -> {name, %{default: value, description: nil}} end)

    for {heading, args} <- [{"📝 Default Arguments:", default_args}, {"📝 Global Arguments:", definition.args_}],
        args = visible_args(args),
        args != [] do
      IO.puts(heading)
      display_args(args, "   ")
      IO.puts("")
    end

    IO.puts("📝 Description:")

    definition.description
    |> String.trim()
    |> String.split("\n")
    |> Enum.each(&IO.puts("   #{IO.ANSI.format([:faint, &1])}"))

    IO.puts("")

    shell_status = if function_exported?(mod, :shell, 3), do: "Available", else: "Not Available"
    IO.puts("🐚 Shell Access: #{IO.ANSI.format([:faint, shell_status])}")
    IO.puts("")
  end

  defp display_pipeline_targets(%{default_targets: defaults}, definition, hidden?) do
    IO.puts("🎯 Default Targets: #{IO.ANSI.format([:faint, :green, inspect(defaults)])}")
    IO.puts("")
    IO.puts("📋 Targets:")
    IO.puts("")

    for stage <- definition.stages, hidden? or not stage.private do
      display_stage(stage)
    end
  end

  defp display_stage(%Pix.Pipeline.SDK.Stage{
         stage: name,
         args_: args,
         outputs: outputs,
         description: description,
         private: private,
         cache: cache,
         docker_access: docker_access
       }) do
    stage_format = if private, do: [:faint, :green], else: [:green]
    IO.puts("   ▶️ #{IO.ANSI.format(stage_format ++ [name])}")

    if description, do: IO.puts("      • Description: #{IO.ANSI.format([:faint, description])}")
    if private, do: IO.puts("      • Private: true")
    if not cache, do: IO.puts("      • Cache: #{IO.ANSI.format([:faint, "Disabled"])}")
    if docker_access, do: IO.puts("      • Docker access: true")

    args = visible_args(args)

    if args != [] do
      IO.puts("      • Arguments:")
      display_args(args, "        - ")
    end

    if outputs != [] do
      IO.puts("      • Outputs:")

      for output <- outputs do
        IO.puts("        - #{IO.ANSI.format([:yellow, :faint, output])}")
      end
    end

    IO.puts("")
  end

  defp visible_args(args) do
    for {name, arg} <- args, name = to_string(name), not String.starts_with?(name, "PIX_"), do: {name, arg}
  end

  defp display_args(args, indent) do
    for {name, arg} <- args do
      summary = Pix.Pipeline.arg_summary(arg)
      summary = if summary, do: ": #{summary}", else: ""
      IO.puts([indent, IO.ANSI.format([:faint, :blue, name, :reset, :faint, summary])])
    end
  end
end
