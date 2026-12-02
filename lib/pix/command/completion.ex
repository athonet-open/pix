defmodule Pix.Command.Completion do
  @moduledoc false

  @fish_script_path Path.join(__DIR__, "../../../shell_completions/pix.fish")
  @external_resource @fish_script_path
  @fish_script File.read!(@fish_script_path)

  @spec script(OptionParser.argv()) :: :ok
  def script(argv) do
    case argv do
      ["fish"] ->
        IO.puts(@fish_script)

      _ ->
        IO.puts("Unsupported shell type")
        raise Pix.Error
    end

    :ok
  end

  @spec complete(shell_type :: String.t(), OptionParser.argv(), Pix.Config.t()) :: :ok
  def complete("fish", argv, config) do
    case argv do
      ["pipeline"] ->
        config.pipelines
        |> Enum.map_join("\n", fn {pipeline_name, pipeline} ->
          [description | _] = Pix.Pipeline.build(pipeline).description |> String.split("\n")
          "#{pipeline_name}\t#{description}"
        end)
        |> IO.puts()

      ["target", pipeline_name] ->
        Pix.Pipeline.build(config.pipelines[pipeline_name]).stages
        |> Enum.reject(& &1.private)
        |> Enum.map_join("\n", &"#{&1.stage}\t#{&1.description}")
        |> IO.puts()

      ["arg", pipeline_name, target] ->
        definition = Pix.Pipeline.build(config.pipelines[pipeline_name])

        definition.stages
        |> Enum.reject(& &1.private)
        |> Enum.find(&(&1.stage == target))
        |> then(&Map.merge(definition.args_, &1.args_))
        |> Enum.map_join("\n", &arg_completion/1)
        |> IO.puts()

      _ ->
        :ok
    end
  end

  defp arg_completion({arg_name, arg}) do
    case Pix.Pipeline.arg_summary(arg) do
      nil -> to_string(arg_name)
      summary -> "#{arg_name}\t#{summary}"
    end
  end
end
