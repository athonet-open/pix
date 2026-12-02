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

  test "notifies nothing when no pipeline is outdated" do
    repo = create_git_repo(%{"pipeline.exs" => File.read!("pipeline.exs")})
    write_pix_exs(~s(%{pipelines: %{"app" => %{from: %{git: "#{repo}", ref: "main"}}}}))
    {config, _output} = with_io(&Pix.Config.get/0)
    System.delete_env("CI")

    task = Pix.CacheCheck.start(config)
    await_task_exit(task)

    assert capture_io(fn -> Pix.CacheCheck.maybe_notify(task) end) == ""
  end

  @spec short_sha(String.t()) :: String.t()
  defp short_sha(sha), do: String.slice(sha, 0, 7)
end
