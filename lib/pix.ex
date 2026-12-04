defmodule Pix do
  @moduledoc false

  # main/1 halts the VM. The escript runs it.
  # coveralls-ignore-start
  @spec main(OptionParser.argv()) :: :ok
  def main(argv) do
    cli(argv)
  rescue
    e in Pix.Error ->
      if e.message, do: Pix.Report.error(e.message)
      System.halt(e.exit_status)
  end

  # coveralls-ignore-stop

  @spec cli(OptionParser.argv()) :: :ok
  def cli(["__complete_" <> shell_type | sub_argv]) do
    Pix.Report.disable()
    Pix.Command.Completion.complete(shell_type, sub_argv, Pix.Config.get())
  end

  def cli(["completion_script" | sub_argv]) do
    Pix.Report.disable()
    Pix.Command.Completion.script(sub_argv)
  end

  def cli(["version" | _]) do
    IO.puts(Application.fetch_env!(:pix, :version))
  end

  # credo:disable-for-next-line Credo.Check.Refactor.CyclomaticComplexity
  def cli(argv) do
    # The stdout of `spec` and of `ls --format json` is their output only
    if machine_output?(argv), do: Pix.Report.use_stderr()

    Pix.Report.info("pix v#{Application.fetch_env!(:pix, :version)}\n\n")

    Pix.System.setup()

    user_settings = load_user_setting(argv)

    upgrade_check =
      case argv do
        ["upgrade" | _] -> nil
        _ -> Pix.UpgradeCheck.start()
      end

    config = Pix.Config.get()

    cache_check =
      case argv do
        ["cache" | _] -> nil
        _ -> if config != nil, do: Pix.CacheCheck.start(config)
      end

    case argv do
      ["cache" | sub_argv] ->
        Pix.Command.Cache.cmd(config!(config), sub_argv)

      ["ls" | sub_argv] ->
        Pix.Command.Ls.cmd(user_settings, config!(config), sub_argv)

      ["graph" | sub_argv] ->
        Pix.Command.Graph.cmd(user_settings, config!(config), sub_argv)

      ["run" | sub_argv] ->
        Pix.Docker.setup_buildx()
        Pix.Command.Run.cmd(user_settings, config!(config), sub_argv)

      ["spec" | sub_argv] ->
        Pix.Command.Spec.cmd(user_settings, config!(config), sub_argv)

      ["shell" | sub_argv] ->
        Pix.Docker.setup_buildx()
        Pix.Command.Shell.cmd(user_settings, config!(config), sub_argv)

      ["upgrade" | sub_argv] ->
        Pix.Command.Upgrade.cmd(user_settings, sub_argv)

      ["setup" | sub_argv] ->
        # coveralls-ignore-next-line
        Pix.Command.Setup.cmd(sub_argv)

      ["help" | sub_argv] ->
        Pix.Command.Help.cmd(sub_argv)

      cmd ->
        raise Pix.Error, "Unknown command #{inspect(cmd)}\n"
    end

    Pix.UpgradeCheck.maybe_notify(upgrade_check)
    Pix.CacheCheck.maybe_notify(cache_check)

    :ok
  end

  @spec config!(Pix.Config.t() | nil) :: Pix.Config.t()
  defp config!(nil) do
    raise Pix.Error, "Cannot find a .pix.exs file in the current working directory\n"
  end

  defp config!(config), do: config

  @spec load_user_setting(OptionParser.argv()) :: Pix.UserSettings.t()
  defp load_user_setting(argv) do
    maybe_run_setup_wizard(argv)

    user_settings = Pix.UserSettings.get()

    for {var_name, var_value} <- user_settings.env do
      System.put_env(var_name, var_value)
    end

    user_settings
  end

  defp maybe_run_setup_wizard(argv) do
    command = List.first(argv, "")
    skip_commands = ~w(help setup upgrade completion_script)

    skip? =
      command in skip_commands or
        String.starts_with?(command, "__complete_") or
        Pix.Env.ci?() or
        File.regular?(Pix.UserSettings.settings_path()) or
        not Pix.IO.tty?()

    # The setup wizard reads interactive input from fd 0.
    # coveralls-ignore-start
    unless skip? do
      Pix.Report.internal("No user settings found. Starting setup wizard...\n")

      case Pix.SetupWizard.run() do
        {:ok, settings} ->
          Pix.SetupWizard.save(settings)

        :abort ->
          Pix.Report.info("Saving empty configuration to skip wizard on next run.\n")
          Pix.SetupWizard.save(%{})
      end
    end

    # coveralls-ignore-stop
  end

  defp machine_output?(["spec" | _]), do: true

  defp machine_output?(["ls" | argv]) do
    {opts, _args, _invalid} = OptionParser.parse(argv, switches: [format: :string])
    opts[:format] == "json"
  end

  defp machine_output?(_argv), do: false
end
