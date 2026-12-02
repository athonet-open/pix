defmodule Pix.Command.RunTest do
  use Pix.CommandCase

  @moduletag fixture: "project"

  test "builds the default targets of the pipeline with docker buildx build" do
    assert {:ok, _stdout, _stderr} = pix(["run", "app"])

    assert [argv] = docker_build_calls()
    assert option_values(argv, "--target") == ["app.pipeline"]
    assert option_values(argv, "--platform") == ["linux/amd64"]
    assert option_values(argv, "--build-context") == ["pipeline_ctx=."]
    assert option_values(argv, "--build-arg") == ["GREETING=hello"]
    assert List.last(argv) == "."

    assert [dockerfile_path] = option_values(argv, "--file")
    dockerfile = File.read!(dockerfile_path)
    assert dockerfile =~ "FROM docker.io/library/alpine:3 AS app.base\n"
    assert dockerfile =~ ~s(FROM scratch AS app.pipeline\nCOPY --from="app.test" /pix.nothing* /)
  end
end
