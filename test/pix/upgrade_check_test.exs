defmodule Pix.UpgradeCheckTest do
  use Pix.CommandCase

  import ExUnit.CaptureIO

  setup do
    System.delete_env("CI")
    %{version: Application.fetch_env!(:pix, :version)}
  end

  test "outside CI, notifies a newer version", %{version: version} do
    serve_github_tags(~s([{"name": "v999.0.0"}]))

    task = Pix.UpgradeCheck.start()
    await_task_exit(task)
    output = capture_io(fn -> Pix.UpgradeCheck.maybe_notify(task) end)

    assert output =~ "Pix upgrade available"
    assert output =~ "v#{version} → v999.0.0"
    assert output =~ "Run 'pix upgrade' to update"
  end

  test "notifies on stderr when the report uses stderr" do
    serve_github_tags(~s([{"name": "v999.0.0"}]))
    Pix.Report.use_stderr()

    task = Pix.UpgradeCheck.start()
    await_task_exit(task)
    stderr = capture_io(:stderr, fn -> assert capture_io(fn -> Pix.UpgradeCheck.maybe_notify(task) end) == "" end)

    assert stderr =~ "Pix upgrade available"
  end

  test "notifies nothing for the current version", %{version: version} do
    serve_github_tags(~s([{"name": "v#{version}"}]))

    task = Pix.UpgradeCheck.start()
    await_task_exit(task)
    assert capture_io(fn -> Pix.UpgradeCheck.maybe_notify(task) end) == ""
  end
end
