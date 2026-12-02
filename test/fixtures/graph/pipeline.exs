defmodule Fixture.Graph.Pipeline do
  use Pix.Pipeline.Project
  import Pix.Pipeline.SDK

  @impl true
  def pipeline do
    pipeline("graph")
    |> stage("graph.base", from: "docker.io/library/alpine:3")
    |> stage("graph.build", from: "graph.base")
    |> stage("graph.lint", from: "graph.base")
    |> stage("graph.test", from: "graph.build")
    |> copy("/report", "/report", from: "graph.lint")
  end
end
