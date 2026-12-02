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

  test "fails for an unknown pipeline or more than one pipeline" do
    assert {%Pix.Error{message: message}, _stdout, _stderr} = pix(["ls", "missing"])
    assert message == ~s(Unknown pipeline "missing"\nAvailable pipelines ["app", "tools"]\n)

    assert {%Pix.Error{message: message}, _stdout, _stderr} = pix(["ls", "app", "tools"])
    assert message == ~s('ls' command accepts at most one pipeline but got ["app", "tools"]\n)
  end
end
