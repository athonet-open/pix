defmodule Pix.Command.LsTest do
  use Pix.CommandCase

  @moduletag fixture: "project"

  test "lists the pipelines and their targets" do
    assert {:ok, stdout, _stderr} = pix(["ls", "--verbose"])

    assert stdout =~ "📦 app\n"
    assert stdout =~ "📦 tools\n"
    assert stdout =~ "📝 Default Arguments:\n   GREETING: \"hello\"\n"
    assert stdout =~ "📝 Global Arguments:\n   LOG_LEVEL: \"info\" — Log level of the build\n"
    assert stdout =~ ~s(🎯 Default Targets: ["app.test"]\n)
    assert stdout =~ "▶️ app.build\n      • Description: Build the app\n"

    assert stdout =~ """
           ▶️ app.test
                 • Description: Test the app
                 • Cache: Disabled
                 • Arguments:
                   - REPORT_FORMAT: "junit" — Format of the test report
                 • Outputs:
                   - /report.xml
           """

    refute stdout =~ "app.base"
  end

  test "lists the private stages with --hidden" do
    assert {:ok, stdout, _stderr} = pix(["ls", "--verbose", "--hidden", "app"])

    assert stdout =~ """
           ▶️ app.base
                 • Private: true
                 • Arguments:
                   - GREETING
           """
  end

  @tag fixture: "run_spec"
  test "does not list the PIX_ built-in variables" do
    assert {:ok, stdout, _stderr} = pix(["ls", "--verbose", "--hidden", "app"])

    assert stdout =~
             "📝 Default Arguments:\n   GREETING: \"hello\"\n   TOOL: \"default\"\n   UNDECLARED: \"default\"\n\n"

    refute stdout =~ "Global Arguments"
    refute stdout =~ "PIX_"
  end

  test "lists only the selected pipeline" do
    assert {:ok, stdout, _stderr} = pix(["ls", "tools"])

    assert stdout =~ "📦 tools\n"
    refute stdout =~ "📦 app\n"
  end

  test "prints the pipelines, their details and every stage in the JSON format" do
    assert {:ok, stdout, stderr} = pix(["ls", "--format", "json"])
    assert %{"pipelines" => [app, tools]} = Jason.decode!(stdout)
    assert stderr =~ "pix v"

    assert %{
             "name" => "app",
             "default_args" => %{"GREETING" => "hello"},
             "default_targets" => ["app.test"],
             "args" => %{"LOG_LEVEL" => %{"default" => "info", "description" => "Log level of the build"}}
           } = app

    stages = Map.new(app["stages"], &{&1["name"], &1})

    assert %{"private" => true} = stages["app.base"]

    assert stages["app.test"] == %{
             "name" => "app.test",
             "description" => "Test the app",
             "private" => false,
             "cache" => false,
             "docker_access" => false,
             "args" => %{"REPORT_FORMAT" => %{"default" => "junit", "description" => "Format of the test report"}},
             "outputs" => ["/report.xml"]
           }

    assert %{"name" => "tools", "default_targets" => []} = tools
  end

  @tag fixture: "docker_access"
  test "shows the stages with Docker access" do
    assert {:ok, stdout, _stderr} = pix(["ls", "--verbose", "--hidden"])

    assert stdout =~ "▶️ svc.services\n      • Private: true\n      • Docker access: true\n\n"
    assert stdout =~ "▶️ svc.test\n      • Description: Test with services\n\n"

    assert {:ok, stdout, _stderr} = pix(["ls", "--format", "json"])
    assert %{"pipelines" => [%{"stages" => stages}]} = Jason.decode!(stdout)

    assert Map.new(stages, &{&1["name"], &1["docker_access"]}) ==
             %{"svc.services" => true, "svc.test" => false, "svc.lint" => false, "svc.report" => false}
  end

  test "fails with an unknown format" do
    assert {%Pix.Error{message: message}, _stdout, _stderr} = pix(["ls", "--format", "yaml"])
    assert message == ~s(Unknown format "yaml", available formats ["text", "json"]\n)
  end

  test "fails for an unknown pipeline or more than one pipeline" do
    assert {%Pix.Error{message: message}, _stdout, _stderr} = pix(["ls", "missing"])
    assert message == ~s(Unknown pipeline "missing"\nAvailable pipelines ["app", "tools"]\n)

    assert {%Pix.Error{message: message}, _stdout, _stderr} = pix(["ls", "app", "tools"])
    assert message == ~s('ls' command accepts at most one pipeline but got ["app", "tools"]\n)
  end
end
