defmodule Pix.Command.SpecTest do
  use Pix.CommandCase

  @moduletag fixture: "run_spec"

  test "prints the run spec in JSON on stdout and the report on stderr" do
    assert {:ok, stdout, stderr} = pix(["spec", "app"])

    assert %{
             "pipeline" => "app",
             "dockerfile" => dockerfile,
             "build_args" => %{"GREETING" => "hello"},
             "platform" => "linux/amd64"
           } = Jason.decode!(stdout)

    assert dockerfile =~
             ~r/\AARG PIX_PROJECT_NAME\nARG PIX_COMMIT_SHA\nFROM docker.io\/library\/alpine:3 AS app.build\n/

    assert dockerfile =~ ~r/FROM scratch AS app.pipeline\nCOPY --from="app.test" \/pix.nothing\* \/\z/
    assert stderr =~ "pix v"
  end

  describe "several pipelines" do
    test "prints the run spec of each argument in order, also of a pipeline given twice" do
      assert {:ok, stdout, _stderr} = pix(["spec", "plain", "app", "plain"])

      assert [plain, app, plain_again] = run_specs(stdout)
      assert %{"pipeline" => "plain", "dockerfile" => plain_dockerfile} = plain
      assert %{"pipeline" => "app", "dockerfile" => app_dockerfile} = app
      assert plain_dockerfile =~ "FROM scratch AS plain.pipeline\n"
      assert app_dockerfile =~ "FROM scratch AS app.pipeline\n"
      assert plain_again == plain
    end

    test "gives each pipeline the run spec of the pipeline alone" do
      for arch <- ["amd64", "arm64"] do
        System.put_env("PIX_FORCE_PLATFORM_ARCH", arch)

        assert {:ok, stdout, _stderr} = pix(["spec", "app", "plain"])
        assert run_specs(stdout) == [json_run_spec("app"), json_run_spec("plain")]
        assert %{"platform" => "linux/" <> ^arch} = json_run_spec("plain")
      end
    end

    test "applies --arg to every pipeline" do
      assert {:ok, stdout, _stderr} = pix(["spec", "app", "plain", "--arg", "TOOL=cli"])

      assert [app, plain] = run_specs(stdout)
      assert app["build_args"]["TOOL"] == "cli"
      assert plain["build_args"]["TOOL"] == "cli"

      [_, json] = Regex.run(~r/^RUN echo input\.args (.*)$/m, app["dockerfile"])
      assert %{"TOOL" => "cli"} = Jason.decode!(json)
    end

    test "fails with --target" do
      assert {%Pix.Error{message: message}, "", _stderr} = pix(["spec", "--target", "app.build", "app", "plain"])
      assert message == "'spec' command accepts --target with one pipeline only\n"
    end

    test "prints nothing when a pipeline fails, and names it in the error" do
      assert {%Pix.Error{message: message}, "", _stderr} = pix(["spec", "app", "missing"])
      assert String.starts_with?(message, ~s(Pipeline "missing": Unknown pipeline "missing"\n))

      write_pix_exs(
        ~s(%{pipelines: %{"app" => %{from: %{path: ".", sub_dir: "app"}, default_targets: ["app.test"]}, "plain" => %{from: %{path: "plain"}}}})
      )

      assert {%Pix.Error{message: message}, "", _stderr} = pix(["spec", "app", "plain"])

      assert String.starts_with?(
               message,
               ~s(Pipeline "plain": The pipeline has no default targets, select a target with --target\n)
             )
    end
  end

  test "--target selects the target of the run spec" do
    assert {:ok, stdout, _stderr} = pix(["spec", "--target", "app.build", "app"])

    assert Jason.decode!(stdout)["dockerfile"] =~
             ~s(FROM scratch AS app.pipeline\nCOPY --from="app.build" /pix.nothing* /)
  end

  test "fails with an option that does not change the run spec" do
    assert {%Pix.Error{message: "  invalid option: --format\n"}, "", _stderr} = pix(["spec", "app", "--format", "json"])
    assert {%Pix.Error{message: "  invalid option: --output\n"}, "", _stderr} = pix(["spec", "app", "--output"])
  end

  test "fails without a pipeline" do
    assert {%Pix.Error{message: "'spec' command needs at least one pipeline\n"}, "", _stderr} = pix(["spec"])
  end

  test "ignores the cli_opts of the run command in the user settings" do
    write_user_settings(~s(%{command: %{run: %{cli_opts: [target: "app.build", arg: "TOOL=settings"]}}}))

    assert %{"dockerfile" => dockerfile, "build_args" => %{"TOOL" => "default"}} = json_run_spec("app")
    assert dockerfile =~ ~s(FROM scratch AS app.pipeline\nCOPY --from="app.test" /pix.nothing* /)
  end

  describe "build args" do
    test "--arg values take precedence over built-in variables, built-in variables over default args" do
      # Outside a git repository, PIX_PROJECT_NAME is the name of cwd and PIX_COMMIT_SHA is empty
      assert build_args(["--arg", "TOOL=cli", "--arg", "PIX_PIPELINE_TARGET=cli"]) == %{
               "GREETING" => "hello",
               "TOOL" => "cli",
               "PIX_PIPELINE_TARGET" => "cli",
               "PIX_PROJECT_NAME" => "project",
               "PIX_COMMIT_SHA" => ""
             }
    end

    test "the pipeline definition receives the default args, the built-in variables and the --arg values" do
      assert %{"dockerfile" => dockerfile} = json_run_spec(["app", "--arg", "TOOL=cli", "--arg", "PIX_COMMIT_SHA=cli"])

      [_, json] = Regex.run(~r/^RUN echo input\.args (.*)$/m, dockerfile)

      # The default arg PIX_PIPELINE_TARGET stays: the definition receives no PIX_PIPELINE_TARGET built-in variable
      assert %{
               "GREETING" => "hello",
               "TOOL" => "cli",
               "UNDECLARED" => "default",
               "PIX_PROJECT_NAME" => "project",
               "PIX_COMMIT_SHA" => "cli",
               "PIX_PIPELINE_TARGET" => "default"
             } = Jason.decode!(json)
    end

    test "PIX_COMMIT_SHA and PIX_PROJECT_NAME come from the git repository of the project" do
      "file://" <> repo_dir = create_git_repo(%{"README.md" => "repo\n"})
      File.cp_r!(".", Path.join(repo_dir, "ci"))
      File.cd!(Path.join(repo_dir, "ci"))

      assert %{"PIX_COMMIT_SHA" => sha, "PIX_PROJECT_NAME" => project_name} = build_args([])
      assert sha == git_head(repo_dir)
      assert project_name == Path.basename(repo_dir)
    end

    test "--arg NAME takes the value from the environment, and is left out when the variable is not set" do
      System.put_env("GREETING", "from env")

      assert %{"GREETING" => "from env"} = build_args(["--arg", "GREETING"])
      refute Map.has_key?(build_args(["--arg", "FROM_ENV"]), "FROM_ENV")
    end

    test "has only the declared build args and the predefined BuildKit args" do
      build_args =
        build_args([
          "--arg",
          "http_proxy=http://proxy:3128",
          "--arg",
          "BUILDKIT_INLINE_CACHE=1",
          "--arg",
          "UNDECLARED_CLI=value"
        ])

      assert %{"http_proxy" => "http://proxy:3128", "BUILDKIT_INLINE_CACHE" => "1"} = build_args
      refute Map.has_key?(build_args, "UNDECLARED")
      refute Map.has_key?(build_args, "UNDECLARED_CLI")
    end
  end

  describe "Pix.Project.run_spec/1" do
    test "returns the run spec of another pipeline of the project to a pipeline definition" do
      write_user_settings(~s(%{command: %{run: %{cli_opts: [arg: "GREETING=settings"]}}}))

      assert {:ok, stdout, _stderr} = pix(["spec", "reader"])
      stdout = Jason.decode!(stdout)["dockerfile"]

      assert stdout =~ "RUN echo app platform linux/amd64\n"
      assert stdout =~ "RUN echo app GREETING settings\n"
      assert stdout =~ "RUN echo app FROM scratch AS app.pipeline\n"
    end

    test "fails without a loaded project" do
      assert_raise Pix.Error, "No project loaded, run_spec/1 needs the project that pix loads from .pix.exs\n", fn ->
        Pix.Project.run_spec("app")
      end
    end
  end

  describe "dockerignore and pipeline source" do
    test "has the dockerignore patterns of the definition, and the local source as written" do
      assert %{
               "dockerignore" => ["**", "!app", "app/tmp"],
               "source" => %{"path" => ".", "sub_dir" => "app"}
             } = json_run_spec("app")
    end

    test "has no dockerignore patterns when the definition gives none, and no sub_dir when the source has none" do
      assert %{"dockerignore" => [], "source" => source} = json_run_spec("plain")
      assert source == %{"path" => "plain"}
    end

    test "has the git source with the commit of the checkout" do
      repo = create_git_repo(%{"README.md" => "pipelines\n"})
      sha = git_commit(repo, %{"ci/pipeline.exs" => File.read!("plain/pipeline.exs")})
      git_tag(repo, "v1")
      git_commit(repo, %{"README.md" => "next\n"})

      write_pix_exs(
        ~s(%{pipelines: %{"plain" => %{from: %{git: "#{repo}", ref: "v1", sub_dir: "ci"}, default_targets: ["plain.check"]}}})
      )

      assert json_run_spec("plain")["source"] == %{"git" => repo, "ref" => "v1", "sub_dir" => "ci", "commit" => sha}
    end
  end

  defp json_run_spec(argv) do
    assert {:ok, stdout, _stderr} = pix(["spec" | List.wrap(argv)])
    Jason.decode!(stdout)
  end

  # The run specs of the stdout of `pix spec`: one pretty JSON object after the other
  defp run_specs(stdout) do
    ~r/^\{$.*?^\}$/ms |> Regex.scan(stdout) |> Enum.map(fn [json] -> Jason.decode!(json) end)
  end

  defp build_args(argv) do
    assert {:ok, stdout, _stderr} = pix(["spec", "app" | argv])
    Jason.decode!(stdout)["build_args"]
  end
end
