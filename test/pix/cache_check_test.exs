defmodule Pix.CacheCheckTest do
  use Pix.CommandCase

  import ExUnit.CaptureIO

  @moduletag fixture: "project"

  test "outside CI, notifies a pipeline whose remote ref moved" do
    repo = create_git_repo(%{"pipeline.exs" => File.read!("pipeline.exs")})
    write_pix_exs(~s(%{pipelines: %{"app" => %{from: %{git: "#{repo}", ref: "main"}}}}))
    {config, _output} = with_io(&Pix.Config.get/0)
    local_sha = git_head(Path.join([".pipeline/checkout", repo, "main"]))
    remote_sha = git_commit(repo, %{"README.md" => "next\n"})
    System.delete_env("CI")

    task = Pix.CacheCheck.start(config)
    await_task_exit(task)
    output = capture_io(fn -> Pix.CacheCheck.maybe_notify(task) end)

    assert output =~ "Outdated pipelines"
    assert output =~ "• #{Path.basename(repo)}@main (#{short_sha(local_sha)} → #{short_sha(remote_sha)})"
    assert output =~ "Run 'pix cache update' to update"
  end

  test "notifies the first 3 outdated pipelines and the number of the others" do
    stale_pipelines =
      for n <- 1..5 do
        %{path: "/checkout/repo#{n}.git/main", ref: "main", local_sha: "1111111aaa", remote_sha: "2222222bbb"}
      end

    task = Task.async(fn -> stale_pipelines end)
    await_task_exit(task)
    output = capture_io(fn -> Pix.CacheCheck.maybe_notify(task) end)

    assert output =~ "• repo3@main (1111111 → 2222222)"
    refute output =~ "repo4"
    assert output =~ "... and 2 more"
  end

  test "notifies nothing when no pipeline is outdated, or when the check is not done" do
    up_to_date = Task.async(fn -> [] end)
    await_task_exit(up_to_date)
    assert capture_io(fn -> Pix.CacheCheck.maybe_notify(up_to_date) end) == ""

    not_done = Task.async(fn -> Process.sleep(:infinity) end)
    assert capture_io(fn -> Pix.CacheCheck.maybe_notify(not_done) end) == ""
    refute Process.alive?(not_done.pid)
  end

  @spec short_sha(String.t()) :: String.t()
  defp short_sha(sha), do: String.slice(sha, 0, 7)
end
