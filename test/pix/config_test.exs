defmodule Pix.ConfigTest do
  use Pix.CommandCase

  @moduletag fixture: "project"

  @tag fixture: nil
  test "fails in a directory without .pix.exs" do
    assert {%Pix.Error{exit_status: 1, message: message}, _stdout, _stderr} = pix(["ls"])
    assert message == "Cannot find a .pix.exs file in the current working directory\n"
  end

  test "fails and lists each validation error of .pix.exs" do
    write_pix_exs("""
    %{
      pipelines: %{
        :atom_name => %{from: %{path: "."}},
        "bad_args" => %{from: %{path: "."}, default_args: %{"A" => [1]}, default_targets: "app.test"},
        "bad_git" => %{from: %{git: 1, sub_dir: "ci", branch: "main"}},
        "bad_from" => %{from: "."},
        "no_from" => %{default_targets: []},
        "not_a_map" => 1,
        "unknown_key" => %{from: %{path: "."}, targets: []}
      },
      version: 1
    }
    """)

    assert {%Pix.Error{exit_status: 1, message: message}, _stdout, _stderr} = pix(["ls"])

    assert message ==
             """
             Invalid project manifest .pix.exs:
               - project: unknown key :version
               - pipeline name :atom_name must be a string
               - pipeline "bad_args": :default_args must be a map of strings to strings, numbers or booleans
               - pipeline "bad_args": :default_targets must be a list of strings
               - pipeline "bad_from": :from must be a map with either :path or :git
               - pipeline "bad_git" from: missing required key :ref
               - pipeline "bad_git" from: unknown key :branch
               - pipeline "bad_git" from: :git must be a string
               - pipeline "no_from": missing required key :from
               - pipeline "not_a_map" must be a map
               - pipeline "unknown_key": unknown key :targets
             """

    write_pix_exs("%{}")

    assert {%Pix.Error{exit_status: 1, message: message}, _stdout, _stderr} = pix(["ls"])

    assert message ==
             "Invalid project manifest .pix.exs:\n  - project/0 must return a map with a :pipelines map\n"
  end

  test "takes the number and boolean default args as strings" do
    write_pix_exs(~s(%{pipelines: %{"app" => %{from: %{path: "."}, default_args: %{"CT" => true, "JOBS" => 4}}}}))

    assert {:ok, stdout, _stderr} = pix(["ls", "--format", "json"])
    assert %{"pipelines" => [%{"default_args" => %{"CT" => "true", "JOBS" => "4"}}]} = Jason.decode!(stdout)
  end

  test "fails with the compile error of .pix.exs" do
    File.write!(".pix.exs", "defmodule Broken.Project do\n")

    assert {%Pix.Error{exit_status: 1, message: message}, _stdout, _stderr} = pix(["ls"])
    assert message =~ "token missing on .pix.exs:1:28:\n"
    assert message =~ "missing terminator: end"
  end

  test "fails with the compile error of pipeline.exs" do
    File.write!("pipeline.exs", "defmodule Broken.Pipeline do\n")

    assert {%Pix.Error{exit_status: 1, message: message}, _stdout, _stderr} = pix(["ls"])
    assert message =~ "token missing on pipeline.exs:1:29:\n"
    assert message =~ "missing terminator: end"
  end

  test "fails when .pix.exs or pipeline.exs defines more than one module" do
    for {path, reported_path} <- [{".pix.exs", ".pix.exs"}, {"pipeline.exs", "./pipeline.exs"}] do
      content = File.read!(path)
      File.write!(path, content <> "defmodule Test.Extra, do: nil\n")

      assert {%Pix.Error{exit_status: 1, message: message}, _stdout, _stderr} = pix(["ls"])
      assert message == "Expected #{reported_path} to define exactly one module per file\n"

      File.write!(path, content)
    end
  end

  test "a Pix.Error raised while .pix.exs compiles goes up unchanged" do
    File.write!(".pix.exs", ~s(raise Pix.Error, "invalid project\\n"))

    assert {%Pix.Error{exit_status: 1, message: "invalid project\n"}, _stdout, _stderr} = pix(["ls"])
  end

  test "fails when the pipeline source has no pipeline.exs" do
    write_pix_exs(~s(%{pipelines: %{"app" => %{from: %{path: "missing", sub_dir: "ci"}}}}))

    assert {%Pix.Error{exit_status: 1, message: message}, _stdout, _stderr} = pix(["ls"])

    assert message ==
             ~s(Pipeline definition 'missing/ci/pipeline.exs' not found in pipeline source %{path: "missing", sub_dir: "ci"}\n)
  end

  test "fails for an unknown pipeline with the available pipelines" do
    assert {%Pix.Error{exit_status: 1, message: message}, _stdout, _stderr} = pix(["run", "missing"])
    assert message == ~s(Unknown pipeline "missing"\nAvailable pipelines ["app", "tools"]\n)
  end

  test "uses a local path pipeline source with and without a sub-directory, with the path as pipeline context" do
    move_pipeline_exs("pipelines/app/pipeline.exs")

    for source <- [~s(%{path: "pipelines", sub_dir: "app"}), ~s(%{path: "pipelines/app"})] do
      write_pix_exs(~s(%{pipelines: %{"app" => %{from: #{source}}}}))
      assert {:ok, _stdout, _stderr} = pix(["run", "--target", "app.build", "app"])
    end

    assert [sub_dir_argv, path_argv] = docker_build_calls()
    assert option_values(sub_dir_argv, "--build-context") == ["pipeline_ctx=pipelines"]
    assert option_values(path_argv, "--build-context") == ["pipeline_ctx=pipelines/app"]
  end

  test "clones a git pipeline source at the ref and uses the checkout as pipeline context" do
    repo = create_git_repo(%{"README.md" => "pipelines\n"})
    sha = git_commit(repo, %{"ci/pipeline.exs" => File.read!("pipeline.exs")})
    git_tag(repo, "v1")
    git_commit(repo, %{"README.md" => "next\n"})
    File.rm!("pipeline.exs")
    write_pix_exs(~s(%{pipelines: %{"app" => %{from: %{git: "#{repo}", ref: "v1", sub_dir: "ci"}}}}))

    assert {:ok, _stdout, _stderr} = pix(["run", "--target", "app.build", "app"])

    assert [argv] = docker_build_calls()
    assert ["pipeline_ctx=" <> context_dir] = option_values(argv, "--build-context")
    assert String.starts_with?(context_dir, ".pipeline/checkout/")
    assert File.regular?(Path.join(context_dir, "ci/pipeline.exs"))
    assert git_head(context_dir) == sha
    assert dockerfile(argv) =~ "FROM app.base AS app.build\n"
  end

  test "fails when the git clone fails and leaves no checkout directory" do
    repo = create_git_repo(%{"pipeline.exs" => File.read!("pipeline.exs")})
    write_pix_exs(~s(%{pipelines: %{"app" => %{from: %{git: "#{repo}", ref: "missing"}}}}))

    assert {%Pix.Error{exit_status: 1, message: message}, _stdout, _stderr} = pix(["ls"])
    assert message =~ "Remote branch missing not found"
    assert Path.wildcard(".pipeline/checkout/**/missing", match_dot: true) == []
  end

  @spec move_pipeline_exs(Path.t()) :: :ok
  defp move_pipeline_exs(path) do
    File.mkdir_p!(Path.dirname(path))
    File.rename!("pipeline.exs", path)
  end
end
