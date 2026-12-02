defmodule Fixture.RunSpec.Reader do
  use Pix.Pipeline.Project
  import Pix.Pipeline.SDK

  @impl true
  def pipeline_spec(_input) do
    app_run_spec = Pix.Project.run_spec("app")

    pipeline("reader")
    |> stage("reader.check", from: "docker.io/library/alpine:3")
    |> run("echo app platform #{app_run_spec.platform}")
    |> run("echo app GREETING #{app_run_spec.build_args["GREETING"]}")
    |> run("echo app #{app_run_spec.dockerfile |> String.split("\n") |> Enum.find(&(&1 =~ "AS app.pipeline"))}")
  end
end
