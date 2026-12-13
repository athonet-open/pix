defmodule Pix.Command.SpecTest do
  use Pix.CommandCase

  @moduletag fixture: "run_spec"

  test "prints the Dockerfile of the run spec on stdout and the report on stderr" do
    assert {:ok, stdout, stderr} = pix(["spec", "app"])

    assert stdout =~ ~r/\AARG PIX_PROJECT_NAME\nARG PIX_COMMIT_SHA\nFROM docker.io\/library\/alpine:3 AS app.build\n/
    assert stdout =~ ~r/FROM scratch AS app.pipeline\nCOPY --from="app.test" \/pix.nothing\* \/\n\z/
    assert stderr =~ "pix v"
  end

  test "prints the run spec in the JSON format" do
    assert {:ok, stdout, stderr} = pix(["spec", "app", "--format", "json"])

    assert %{"dockerfile" => dockerfile, "build_args" => %{"GREETING" => "hello"}, "platform" => "linux/amd64"} =
             Jason.decode!(stdout)

    assert dockerfile =~ ~s(FROM scratch AS app.pipeline\nCOPY --from="app.test" /pix.nothing* /)
    assert stderr =~ "pix v"
  end

  test "fails with an unknown format" do
    assert {%Pix.Error{message: message}, _stdout, _stderr} = pix(["spec", "app", "--format", "yaml"])
    assert message == ~s(Unknown format "yaml", available formats ["dockerfile", "json"]\n)
  end

  test "fails without a pipeline" do
    assert_one_pipeline_required("spec")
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
      assert {:ok, stdout, _stderr} = pix(["spec", "app", "--arg", "TOOL=cli", "--arg", "PIX_COMMIT_SHA=cli"])

      [_, json] = Regex.run(~r/^RUN echo input\.args (.*)$/m, stdout)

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

  test "applies the cli_opts of the run command in the user settings" do
    write_user_settings(~s(%{command: %{run: %{cli_opts: [target: "app.build", arg: "TOOL=settings"]}}}))

    assert {:ok, stdout, _stderr} = pix(["spec", "app", "--format", "json"])

    assert %{"dockerfile" => dockerfile, "build_args" => %{"TOOL" => "settings"}} = Jason.decode!(stdout)
    assert dockerfile =~ ~s(FROM scratch AS app.pipeline\nCOPY --from="app.build" /pix.nothing* /)
  end

  describe "Pix.Project.run_spec/1" do
    test "returns the run spec of another pipeline of the project to a pipeline definition" do
      write_user_settings(~s(%{command: %{run: %{cli_opts: [arg: "GREETING=settings"]}}}))

      assert {:ok, stdout, _stderr} = pix(["spec", "reader"])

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

  defp json_run_spec(pipeline_name) do
    assert {:ok, stdout, _stderr} = pix(["spec", pipeline_name, "--format", "json"])
    Jason.decode!(stdout)
  end

  defp build_args(argv) do
    assert {:ok, stdout, _stderr} = pix(["spec", "app", "--format", "json" | argv])
    Jason.decode!(stdout)["build_args"]
  end
end
