defmodule Fixture.RunSpec.Plain do
  use Pix.Pipeline.Project
  import Pix.Pipeline.SDK

  @impl true
  def pipeline_spec(_input) do
    pipeline("plain")
    |> stage("plain.check", from: "docker.io/library/alpine:3")
    |> arg("TOOL")
    |> run("echo check")
  end
end
