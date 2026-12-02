defmodule Pix.Command.Setup do
  @moduledoc false

  # The setup wizard reads interactive input from fd 0.
  # coveralls-ignore-start

  @spec cmd(OptionParser.argv()) :: :ok
  def cmd(_argv) do
    Pix.IO.with_input(fn -> do_setup() end)
  end

  defp do_setup do
    path = Pix.UserSettings.settings_path()

    if File.regular?(path) do
      Pix.Report.info("A settings file already exists at: #{path}\n\n")

      if Pix.IO.ask_yes_no("Overwrite existing settings?", false) do
        run_wizard()
      else
        Pix.Report.info("Setup cancelled.\n")
      end
    else
      run_wizard()
    end

    :ok
  end

  defp run_wizard do
    case Pix.SetupWizard.run() do
      {:ok, settings} ->
        Pix.SetupWizard.save(settings)

      :abort ->
        :ok
    end
  end

  # coveralls-ignore-stop
end
