defmodule Pix.Command.CacheTest do
  use Pix.CommandCase

  import ExUnit.CaptureIO

  @moduletag fixture: "project"

  setup do
    repo = create_git_repo(%{"pipeline.exs" => File.read!("pipeline.exs")})

    write_pix_exs(
      ~s(%{pipelines: %{"app" => %{from: %{git: "#{repo}", ref: "main"}}, "tools" => %{from: %{path: "."}}}})
    )

    %{repo: repo, checkout_dir: Path.join([".pipeline/checkout", repo, "main"])}
  end

  test "info lists the pipelines with a git pipeline source as cached, the other pipelines and the default builder",
       %{repo: repo, checkout_dir: checkout_dir} do
    assert {:ok, stdout, _stderr} = pix(["cache", "info"])

    assert stdout =~ git_pipeline_report(repo, "CACHED #{checkout_dir}")
    assert stdout =~ ~s(  - tools: local pipeline %{path: "."}\n)
    assert stdout =~ "\nBUILDKIT:\n  builder: fake-context\n"
  end

  test "info lists the pix builder selected by the environment" do
    System.put_env("PIX_DOCKER_BUILDKIT_VERSION", "v1.2.3")

    assert {:ok, stdout, _stderr} = pix(["cache", "info"])

    assert stdout =~ "\nBUILDKIT:\n  builder: pix-buildkit-v1.2.3-\n"
  end

  test "info and update report a pipeline with a git pipeline source and no checkout as not cached", %{
    repo: repo,
    checkout_dir: checkout_dir
  } do
    {config, _output} = with_io(&Pix.Config.get/0)
    File.rm_rf!(checkout_dir)

    # Pix.cli/1 checks out the git pipeline sources before the cache command runs,
    # so the cache command runs here on a config that is loaded before the checkout is removed.
    for subcommand <- ["info", "update"] do
      stdout = capture_io(fn -> Pix.Command.Cache.cmd(config, [subcommand]) end)
      assert stdout =~ git_pipeline_report(repo, "NOT CACHED")
    end
  end

  test "outdated fails with the local and remote SHA after the remote ref moves, until update updates the checkout",
       %{repo: repo, checkout_dir: checkout_dir} do
    assert {:ok, stdout, _stderr} = pix(["cache", "outdated"])
    assert stdout =~ "All cached pipelines are up-to-date.\n"

    local_sha = git_head(checkout_dir)
    remote_sha = git_commit(repo, %{"README.md" => "next\n"})

    assert {%Pix.Error{exit_status: 1, message: nil}, stdout, _stderr} = pix(["cache", "outdated"])

    assert stdout =~
             "  - #{checkout_dir} (main)\n    local:  #{local_sha}\n    remote: #{remote_sha}\n"

    assert {:ok, stdout, _stderr} = pix(["cache", "update"])
    assert stdout =~ git_pipeline_report(repo, "UPDATED #{checkout_dir}")
    assert git_head(checkout_dir) == remote_sha

    assert {:ok, stdout, _stderr} = pix(["cache", "outdated"])
    assert stdout =~ "All cached pipelines are up-to-date.\n"
  end

  test "clear removes the checkouts of the git pipeline sources", %{repo: repo, checkout_dir: checkout_dir} do
    assert {:ok, stdout, _stderr} = pix(["cache", "clear"])

    assert stdout =~ git_pipeline_report(repo, "CLEARED #{checkout_dir}")
    refute stdout =~ "tools"
    refute File.exists?(checkout_dir)
  end

  test "fails for an unknown subcommand" do
    assert {%Pix.Error{message: ~s(Unknow cache command ["missing"]\n)}, _stdout, _stderr} =
             pix(["cache", "missing"])
  end

  @spec git_pipeline_report(String.t(), String.t()) :: String.t()
  defp git_pipeline_report(repo, status), do: "  - app: git pipeline #{repo}@main\n    #{status}\n"
end
