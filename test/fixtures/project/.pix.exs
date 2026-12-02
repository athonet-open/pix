defmodule Fixture.Project do
  use Pix.Project

  @impl true
  def project do
    %{
      pipelines: %{
        "app" => %{
          from: %{path: "."},
          default_args: %{"GREETING" => "hello"},
          default_targets: ["app.test"]
        },
        "tools" => %{
          from: %{path: "."}
        }
      }
    }
  end
end
