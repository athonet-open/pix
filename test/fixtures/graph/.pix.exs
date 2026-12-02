defmodule Fixture.Graph.Project do
  use Pix.Project

  @impl true
  def project do
    %{pipelines: %{"diamond" => %{from: %{path: "."}}}}
  end
end
