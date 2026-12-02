defmodule Pix.Command.LsTest do
  use Pix.CommandCase

  @moduletag fixture: "project"

  test "lists the pipelines and their targets" do
    assert {:ok, stdout, _stderr} = pix(["ls", "--verbose"])

    assert stdout =~ "📦 app\n"
    assert stdout =~ "📦 tools\n"
    assert stdout =~ ~s(🎯 Default Targets: ["app.test"]\n)
    assert stdout =~ "▶️ app.build\n      • Description: Build the app\n"
    assert stdout =~ "▶️ app.test\n      • Description: Test the app\n"
    refute stdout =~ "app.base"
  end
end
