defmodule Fixture.RunSpec.App do
  use Pix.Pipeline.Project
  import Pix.Pipeline.SDK

  @impl true
  def pipeline_spec(input) do
    pipeline("app", dockerignore: ["**", "!app", "app/tmp"])
    |> global_arg("PIX_PROJECT_NAME")
    |> global_arg("PIX_COMMIT_SHA")
    |> stage("app.build", from: "docker.io/library/alpine:3")
    |> arg("GREETING")
    |> arg("TOOL")
    |> arg("FROM_ENV")
    |> arg("PIX_PIPELINE_TARGET")
    |> run("echo ${GREETING}")
    |> stage("app.test", from: "app.build")
    |> run("echo test")
    |> run("echo input.args #{Jason.encode!(input.args)}")
  end
end
