defmodule Pix.Command.Spec do
  @moduledoc false

  @formats ["dockerfile", "json"]

  @spec cmd(Pix.UserSettings.t(), Pix.Config.t(), OptionParser.argv()) :: :ok
  def cmd(user_settings, config, argv) do
    {cli_opts, args} = Pix.Command.Run.parse_cli_opts!(user_settings, argv, format: :string)
    {format, run_cli_opts} = Keyword.pop(cli_opts, :format, "dockerfile")

    if format not in @formats do
      raise Pix.Error, "Unknown format #{inspect(format)}, available formats #{inspect(@formats)}\n"
    end

    case args do
      [pipeline_name] ->
        run_spec = Pix.Pipeline.run_spec(Pix.Config.pipeline!(config, pipeline_name), run_cli_opts)

        case format do
          "dockerfile" -> IO.puts(run_spec.dockerfile)
          "json" -> IO.puts(Jason.encode!(run_spec, pretty: true))
        end

      _ ->
        raise Pix.Error, "'spec' command accepts exactly one pipeline but got #{inspect(args)}\n"
    end

    :ok
  end
end
