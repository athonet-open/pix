defmodule Pix.Command.Shell do
  @moduledoc false

  @cli_args [
    arg: [:string, :keep],
    host: :boolean,
    secret: [:string, :keep],
    ssh: [:string, :keep],
    target: :string
  ]

  @spec cmd(Pix.UserSettings.t(), Pix.Config.t(), OptionParser.argv()) :: :ok
  def cmd(user_settings, config, argv) do
    {cli_opts, args} = Pix.Helper.option_parser_parse!(argv, strict: @cli_args)
    cli_opts = Keyword.merge(user_settings.command.shell.cli_opts, cli_opts)

    case args do
      [pipeline_name | cmd_args] ->
        Pix.Pipeline.shell(pipeline_name, Pix.Config.pipeline!(config, pipeline_name), cli_opts, cmd_args)

      _ ->
        Pix.Report.error("'shell' command accept exactly one pipeline but got #{inspect(args)}\n")
        System.halt(1)
    end

    :ok
  end
end
