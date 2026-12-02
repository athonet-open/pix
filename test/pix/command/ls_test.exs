defmodule Pix.Command.LsTest do
  use Pix.CommandCase

  @moduletag fixture: "project"

  test "lists the pipelines and their targets" do
    assert {:ok, stdout, _stderr} = pix(["ls", "--verbose"])

    assert stdout =~ "📦 app\n"
    assert stdout =~ "📦 tools\n"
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

  test "lists only the selected pipeline" do
    assert {:ok, stdout, _stderr} = pix(["ls", "tools"])

    assert stdout =~ "📦 tools\n"
    refute stdout =~ "📦 app\n"
  end
end
