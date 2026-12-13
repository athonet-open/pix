defmodule Fixture.RunSpec.Project do
  use Pix.Project

  @impl true
  def project do
    %{
      pipelines: %{
        "app" => %{
          from: %{path: ".", sub_dir: "app"},
          default_args: %{
            "GREETING" => "hello",
            "TOOL" => "default",
            "PIX_PIPELINE_TARGET" => "default",
            "PIX_PROJECT_NAME" => "default",
            "UNDECLARED" => "default"
          },
          default_targets: ["app.test"]
        },
        "plain" => %{
          from: %{path: "plain"},
          default_targets: ["plain.check"]
        },
        "reader" => %{
          from: %{path: ".", sub_dir: "reader"},
          default_targets: ["reader.check"]
        }
      }
    }
  end
end
