defmodule Pix.Command.Spec do
  @moduledoc false

  # Only the options that change the run spec. The user settings do not apply: the run spec does
  # not depend on the host that prints it.
  @cli_args [
    arg: [:string, :keep],
    target: :string
  ]

  @spec cmd(Pix.Config.t(), OptionParser.argv()) :: :ok
  def cmd(config, argv) do
    {cli_opts, pipeline_names} = Pix.Helper.option_parser_parse!(argv, strict: @cli_args)

    cond do
      pipeline_names == [] ->
        raise Pix.Error, "'spec' command needs at least one pipeline\n"

      Keyword.has_key?(cli_opts, :target) and length(pipeline_names) > 1 ->
        raise Pix.Error, "'spec' command accepts --target with one pipeline only\n"

      true ->
        :ok
    end

    # All the run specs or none: an error leaves stdout empty
    pipeline_names
    |> Enum.map(&pipeline_run_spec(config, &1, cli_opts))
    |> Enum.each(&IO.puts(Jason.encode!(&1, pretty: true)))
  end

  @spec pipeline_run_spec(Pix.Config.t(), Pix.Config.pipeline_name(), Pix.Pipeline.run_cli_opts()) :: map()
  defp pipeline_run_spec(config, pipeline_name, cli_opts) do
    config
    |> Pix.Config.pipeline!(pipeline_name)
    |> Pix.Pipeline.run_spec(cli_opts)
    |> Map.put(:pipeline, pipeline_name)
  rescue
    e in Pix.Error ->
      reraise %{e | message: ~s(Pipeline "#{pipeline_name}": #{e.message})}, __STACKTRACE__
  end
end
