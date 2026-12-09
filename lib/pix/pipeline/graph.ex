defmodule Pix.Pipeline.Graph do
  @moduledoc false

  @type edge() :: {from_node :: gnode(), to_node :: gnode()}
  @type gnode() :: String.t()
  @type t() :: [edge() | gnode()]

  @spec get(Pix.Pipeline.SDK.t()) :: t()
  def get(%Pix.Pipeline.SDK{} = definition) do
    stage_nodes = for stage <- definition.stages, do: stage.stage

    stage_deps_edges =
      for stage <- definition.stages,
          instruction <- stage.instructions,
          depends_from <- instruction_deps(instruction),
          depends_from != Pix.Pipeline.SDK.pipeline_ctx(),
          uniq: true,
          do: {depends_from, stage.stage}

    stage_nodes ++ stage_deps_edges
  end

  # The stages and images that an instruction reads: `FROM`, `COPY --from` and the `from=` of `RUN --mount`.
  @spec instruction_deps(Pix.Pipeline.SDK.instruction()) :: [gnode()]
  defp instruction_deps({"FROM", _opts, [from_arg]}), do: [from_arg |> String.split(" ") |> hd()]
  defp instruction_deps({"COPY", opts, _args}), do: List.wrap(opts[:from])

  defp instruction_deps({"RUN", opts, _args}) do
    for {:mount, mount} <- opts,
        "from=" <> depends_from <- String.split(mount, ","),
        do: depends_from
  end

  defp instruction_deps(_instruction), do: []

  @spec roots(t()) :: [gnode()]
  def roots(dag) do
    all_nodes = nodes(dag)
    child_nodes = MapSet.new(Enum.map(edges(dag), &elem(&1, 1)))
    MapSet.difference(all_nodes, child_nodes) |> MapSet.to_list()
  end

  @spec roots(t()) :: [gnode()]
  def nodes(dag), do: MapSet.new(Enum.flat_map(edges(dag), &Tuple.to_list/1) ++ single_nodes(dag))

  @spec edges(t()) :: [edge()]
  def edges(dag), do: dag |> Enum.split_with(&is_tuple/1) |> elem(0)

  @spec single_nodes(t()) :: [gnode()]
  def single_nodes(dag), do: dag |> Enum.split_with(&is_tuple/1) |> elem(1)

  @spec adjacency_list(t()) :: %{gnode() => [child :: gnode()]}
  def adjacency_list(dag), do: dag |> edges() |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
end
