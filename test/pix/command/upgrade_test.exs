defmodule Pix.Command.UpgradeTest do
  use Pix.CommandCase

  @install_argv ~w(escript.install --force github athonet-open/pix ref v999.0.0)

  setup do
    serve_github_tags(~s([{"name": "v999.0.0"}]))
  end

  test "installs the latest version with mix escript.install, --dry-run only reports it" do
    assert {:ok, stdout, _stderr} = pix(["upgrade", "--dry-run"])
    assert stdout =~ "A new version of Pix is available: 999.0.0\n"
    assert mix_calls() == []

    assert {:ok, stdout, _stderr} = pix(["upgrade"])
    assert stdout =~ "A new version of Pix is available: 999.0.0\nUpdating ...\nUpdate complete\n"
    assert mix_calls() == [@install_argv]
  end

  test "fails when mix escript.install fails" do
    set_mix_exit_status(3)

    assert {%Pix.Error{message: "Upgrade failed: mix escript.install exited with status 3\n"}, _stdout, _stderr} =
             pix(["upgrade"])
  end

  test "reports that pix is up to date and installs nothing" do
    serve_github_tags(~s([{"name": "v#{Application.fetch_env!(:pix, :version)}"}]))

    assert {:ok, stdout, _stderr} = pix(["upgrade"])
    assert stdout =~ "Pix is up to date\n"
    assert mix_calls() == []
  end

  test "reports an HTTP error status, a connection error and an unexpected response body" do
    serve_github_tags(nil)
    assert {:ok, stdout, _stderr} = pix(["upgrade"])
    assert stdout =~ "Upgrade check failed: HTTP 404"
    assert stdout =~ "Upgrade failed: could not fetch latest version from GitHub\n"

    Application.put_env(:pix, :github_api_url, "http://127.0.0.1:1")
    assert {:ok, stdout, _stderr} = pix(["upgrade"])
    assert stdout =~ "Upgrade check failed: {:failed_connect,"

    serve_github_tags("[]")
    assert {:ok, stdout, _stderr} = pix(["upgrade"])
    assert stdout =~ ~s(Upgrade failed: "Failed to parse latest version from GitHub"\n)

    assert mix_calls() == []
  end
end
