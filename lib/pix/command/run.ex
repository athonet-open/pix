defmodule Pix.Command.Run do
  @moduledoc false

  @cli_args [
    arg: [:string, :keep],
    no_cache: :boolean,
    no_cache_filter: [:string, :keep],
    output: :boolean,
    progress: :string,
    save: :string,
    secret: [:string, :keep],
    ssh: [:string, :keep],
    tag: :string,
    target: :string
  ]

  @spec cmd(Pix.UserSettings.t(), Pix.Config.t(), OptionParser.argv()) :: :ok
  def cmd(user_settings, config, argv) do
    {cli_opts, args} = parse_cli_opts!(user_settings, argv)

    case args do
      [pipeline_name] ->
        Pix.Pipeline.run(Pix.Config.pipeline!(config, pipeline_name), cli_opts)

      _ ->
        raise Pix.Error, "'run' command accepts exactly one pipeline but got #{inspect(args)}\n"
    end

    :ok
  end

  @spec parse_cli_opts!(Pix.UserSettings.t(), OptionParser.argv(), keyword()) ::
          {OptionParser.parsed(), args :: [String.t()]}
  def parse_cli_opts!(user_settings, argv, extra_cli_args \\ []) do
    {cli_opts, args} = Pix.Helper.option_parser_parse!(argv, strict: extra_cli_args ++ @cli_args)
    cli_opts = Keyword.merge(user_settings.command.run.cli_opts, cli_opts)
    validate_cli_opts!(cli_opts)
    {cli_opts, args}
  end

  @spec validate_cli_opts!(OptionParser.parsed()) :: :ok
  defp validate_cli_opts!(cli_opts) do
    if Keyword.has_key?(cli_opts, :tag) and not Keyword.has_key?(cli_opts, :target) do
      raise Pix.Error, "--tag option requires a --target\n"
    end

    if Keyword.has_key?(cli_opts, :save) and
         (not Keyword.has_key?(cli_opts, :target) or not Keyword.has_key?(cli_opts, :tag)) do
      raise Pix.Error, "--save option requires both --target and --tag\n"
    end

    :ok
  end
end
