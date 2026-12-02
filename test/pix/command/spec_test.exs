defmodule Pix.Command.SpecTest do
  use Pix.CommandCase

  @moduletag fixture: "run_spec"

  test "prints the Dockerfile of the run spec on stdout and the report on stderr" do
    assert {:ok, stdout, stderr} = pix(["spec", "app"])

    assert stdout =~ ~r/\AARG PIX_PROJECT_NAME\nFROM docker.io\/library\/alpine:3 AS app.build\n/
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

  test "fails without exactly one pipeline" do
    assert {%Pix.Error{message: message}, _stdout, _stderr} = pix(["spec"])
    assert message == "'spec' command accept exactly one pipeline but got []\n"

    assert {%Pix.Error{message: message}, _stdout, _stderr} = pix(["spec", "app", "reader"])
    assert message == ~s('spec' command accept exactly one pipeline but got ["app", "reader"]\n)
  end

  describe "build args" do
    test "--arg values take precedence over built-in variables, built-in variables over default args" do
      assert build_args(["--arg", "TOOL=cli", "--arg", "PIX_PROJECT_NAME=cli"]) == %{
               "GREETING" => "hello",
               "TOOL" => "cli",
               "PIX_PIPELINE_TARGET" => "app.pipeline",
               "PIX_PROJECT_NAME" => "cli"
             }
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

  defp write_user_settings(settings) do
    path = Path.join(System.fetch_env!("HOME"), ".config/pix/settings.exs")
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, settings)
  end

  defp build_args(argv) do
    assert {:ok, stdout, _stderr} = pix(["spec", "app", "--format", "json" | argv])
    Jason.decode!(stdout)["build_args"]
  end
end
