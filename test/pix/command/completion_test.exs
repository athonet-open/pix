defmodule Pix.Command.CompletionTest do
  use Pix.CommandCase

  @moduletag fixture: "project"

  @fish_script File.read!(Path.expand("../../../shell_completions/pix.fish", __DIR__))

  describe "completion_script" do
    test "prints the fish completion script" do
      assert {:ok, stdout, _stderr} = pix(["completion_script", "fish"])
      assert stdout == @fish_script <> "\n"
    end

    test "fails for another shell" do
      assert {%Pix.Error{exit_status: 1, message: nil}, stdout, _stderr} = pix(["completion_script", "bash"])
      assert stdout == "Unsupported shell type\n"
    end
  end

  describe "fish completion" do
    test "lists the pipeline names with their descriptions" do
      assert {:ok, stdout, _stderr} = pix(["__complete_fish", "pipeline"])
      assert lines(stdout) == ["app\tFixture pipeline", "tools\tFixture pipeline"]
    end

    test "lists the targets of a pipeline with their descriptions" do
      assert {:ok, stdout, _stderr} = pix(["__complete_fish", "target", "app"])
      assert lines(stdout) == ["app.build\tBuild the app", "app.test\tTest the app"]
    end

    @tag fixture: "run_spec"
    test "lists the global args and the stage args of a target" do
      assert {:ok, stdout, _stderr} = pix(["__complete_fish", "arg", "app", "app.build"])

      assert lines(stdout) ==
               ["FROM_ENV", "GREETING", "PIX_COMMIT_SHA", "PIX_PIPELINE_TARGET", "PIX_PROJECT_NAME", "TOOL"]
    end

    test "lists the args of a target with their default values and descriptions" do
      assert {:ok, stdout, _stderr} = pix(["__complete_fish", "arg", "app", "app.test"])

      assert lines(stdout) == [
               "LOG_LEVEL\t\"info\" — Log level of the build",
               "REPORT_FORMAT\t\"junit\" — Format of the test report"
             ]
    end

    test "prints nothing for an unknown completion" do
      assert {:ok, "", _stderr} = pix(["__complete_fish", "unknown"])
    end
  end

  @spec lines(String.t()) :: [String.t()]
  defp lines(stdout), do: stdout |> String.split("\n", trim: true) |> Enum.sort()
end
