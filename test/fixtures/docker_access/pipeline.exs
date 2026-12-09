defmodule Fixture.DockerAccess.Pipeline do
  use Pix.Pipeline.Project
  import Pix.Pipeline.SDK

  @impl true
  def pipeline do
    pipeline("svc")
    |> stage("svc.services", from: "docker.io/library/alpine:3", private: true)
    |> run("docker run --rm docker.io/library/alpine:3 true", docker: true)
    |> stage("svc.test", from: "svc.services", description: "Test with services")
    |> run("echo test")
    |> stage("svc.lint", from: "docker.io/library/alpine:3")
    |> run("echo lint")
    |> stage("svc.report", from: "docker.io/library/alpine:3")
    |> run("cat /services/report", mount: "type=bind,from=svc.services,target=/services")
  end

  @impl true
  def shell(pipeline, shell_stage, from_target) do
    from_target = if from_target == :default, do: "svc.test", else: from_target

    pipeline
    |> stage(shell_stage, from: from_target)
    |> cmd(["sh"])
  end
end
