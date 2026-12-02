defmodule Pix.UserSettingsTest do
  use Pix.CommandCase

  @moduletag fixture: "project"

  test "env sets the environment variables" do
    write_user_settings(~s(%{env: %{"PIX_DOCKER_BUILD_OPTS" => "--add-host example:127.0.0.1"}}))

    assert {:ok, _stdout, _stderr} = pix(["run", "app"])

    assert [argv] = docker_build_calls()
    assert option_values(argv, "--add-host") == ["example:127.0.0.1"]
  end

  test "the cli_opts of the shell and ls commands apply" do
    write_user_settings(~s(%{command: %{shell: %{cli_opts: [host: true]}, ls: %{cli_opts: [verbose: true]}}}))

    assert {:ok, _stdout, _stderr} = pix(["shell", "app"])
    assert {:ok, ls_stdout, _stderr} = pix(["ls"])

    assert [run_argv] = docker_run_calls()
    assert option_values(run_argv, "--network") == ["host"]
    assert ls_stdout =~ "▶️ app.build\n      • Description: Build the app\n"
  end

  test "a settings file that raises fails with the error message" do
    write_user_settings(~s(raise Pix.Error, "invalid settings\\n"))
    assert {%Pix.Error{message: "invalid settings\n"}, _stdout, _stderr} = pix(["ls"])

    write_user_settings(~s(raise "invalid settings"))
    assert {%Pix.Error{message: "invalid settings\n"}, _stdout, _stderr} = pix(["ls"])
  end

  test "without a settings file and without a TTY, pix does not start the setup wizard outside CI" do
    System.delete_env("CI")
    System.put_env("PIX_DISABLE_UPGRADE_CHECK", "true")
    System.put_env("PIX_DISABLE_CACHE_CHECK", "true")

    assert {:ok, stdout, _stderr} = pix(["ls"])

    refute stdout =~ "setup wizard"
    refute File.exists?(Pix.UserSettings.settings_path())
  end
end
