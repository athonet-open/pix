defmodule Fixture.Pipeline do
  use Pix.Pipeline.Project
  import Pix.Pipeline.SDK

  @impl true
  def pipeline do
    pipeline("app", description: "Fixture pipeline", dockerignore: [".git", "_build"])
    |> global_arg("LOG_LEVEL", "info", description: "Log level of the build")
    |> stage("app.base", from: "docker.io/library/alpine:3", private: true)
    |> arg("GREETING")
    |> stage("app.build", from: "app.base", description: "Build the app")
    |> copy("pipeline.exs", ".", from: pipeline_ctx())
    |> run("echo ${GREETING}")
    |> stage("app.test", from: "app.build", description: "Test the app", cache: false)
    |> arg("REPORT_FORMAT", "junit", description: "Format of the test report")
    |> run("echo test")
    |> output("/report.xml")
  end

  @impl true
  def shell(pipeline, shell_stage, from_target) do
    from_target = if from_target == :default, do: "app.base", else: from_target

    pipeline
    |> stage(shell_stage, from: from_target)
    |> run("apk add --no-cache bash")
    |> cmd(["bash"])
  end
end
