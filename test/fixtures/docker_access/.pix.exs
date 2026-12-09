defmodule Fixture.DockerAccess.Project do
  use Pix.Project

  @impl true
  def project do
    %{
      pipelines: %{
        "svc" => %{
          from: %{path: "."},
          default_targets: ["svc.test", "svc.lint"]
        }
      }
    }
  end
end
