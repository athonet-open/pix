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
end
