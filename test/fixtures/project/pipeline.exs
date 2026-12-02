defmodule Fixture.Pipeline do
  use Pix.Pipeline.Project
  import Pix.Pipeline.SDK

  @impl true
  def pipeline do
    pipeline("app", description: "Fixture pipeline")
    |> stage("app.base", from: "docker.io/library/alpine:3", private: true)
    |> arg("GREETING")
    |> stage("app.build", from: "app.base", description: "Build the app")
    |> copy("pipeline.exs", ".", from: pipeline_ctx())
    |> run("echo ${GREETING}")
    |> stage("app.test", from: "app.build", description: "Test the app", cache: false)
    |> run("echo test")
  end
end
