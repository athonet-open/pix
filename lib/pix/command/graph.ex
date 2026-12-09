defmodule Pix.Command.Graph do
  @moduledoc false

  @cli_args [format: :string]

  @spec cmd(Pix.UserSettings.t(), Pix.Config.t(), OptionParser.argv()) :: :ok
  def cmd(user_settings, config, argv) do
    {cli_opts, args} = Pix.Helper.option_parser_parse!(argv, strict: @cli_args)
    cli_opts = Keyword.merge(user_settings.command.graph.cli_opts, cli_opts)

    case args do
      [pipeline_name] ->
        definition = Pix.Pipeline.build(Pix.Config.pipeline!(config, pipeline_name))

        case cli_opts[:format] do
          format when format in [nil, "pretty"] ->
            display_graph(pipeline_name, definition)

          "dot" ->
            export_dot(definition)
        end

      _ ->
        raise Pix.Error, "'graph' command accepts exactly one pipeline but got #{inspect(args)}\n"
    end

    :ok
  end

  defp export_dot(definition) do
    dag = Pix.Pipeline.Graph.get(definition)

    dot = [
      "strict digraph {\n",
      for(node <- Pix.Pipeline.Graph.single_nodes(dag), do: [inspect(node), "\n"]),
      for(
        {from_node, to_node} <- Pix.Pipeline.Graph.edges(dag),
        do: [inspect(from_node), " -> ", inspect(to_node), "\n"]
      ),
      for(
        stage <- docker_access_stages(definition),
        do: [inspect(stage), " [label=", inspect("#{stage}\n(Docker access)"), "]\n"]
      ),
      "\n}\n"
    ]

    File.write!("graph.dot", dot)

    Pix.Report.info("Generated graph.dot\n")

    case System.find_executable("dot") do
      nil ->
        Pix.Report.info("'dot' command not found, cannot generate graph.png\n")

      dot ->
        System.cmd(dot, ["-Tpng", "graph.dot", "-o", "graph.png"])
        Pix.Report.info("Generated graph.png\n")
    end
  end

  defp display_graph(pipeline_name, definition) do
    dag = Pix.Pipeline.Graph.get(definition)
    roots = Pix.Pipeline.Graph.roots(dag)
    adj_list = Pix.Pipeline.Graph.adjacency_list(dag)

    ansi_colors = [
      :black,
      :blue,
      :cyan,
      :green,
      :magenta,
      :red,
      :white,
      :yellow,
      :light_black,
      :light_blue,
      :light_cyan,
      :light_green,
      :light_magenta,
      :light_red,
      :light_white,
      :light_yellow
    ]

    docker_access_stages = docker_access_stages(definition)

    node_labels =
      dag
      |> Pix.Pipeline.Graph.nodes()
      |> Enum.zip(Stream.cycle(ansi_colors))
      |> Map.new(fn {node, color} ->
        docker_access = if node in docker_access_stages, do: [:reset, :faint, " (Docker access)"], else: []
        {node, IO.ANSI.format([color, node | docker_access])}
      end)

    Pix.Report.info("\nPipeline graph:\n\n")

    IO.puts(IO.ANSI.format([:bright, pipeline_name]))

    last_root = List.last(roots)

    for root <- roots do
      plot_graph(node_labels, root, adj_list, "", MapSet.new(), root == last_root)
    end

    :ok
  end

  defp docker_access_stages(definition), do: for(%{docker_access: true, stage: stage} <- definition.stages, do: stage)

  defp plot_graph(node_labels, node, adj_list, prefix, seen, is_last) do
    children = Map.get(adj_list, node, [])
    last_child = List.last(children)

    # Print current node with proper spacing
    node_str = Map.fetch!(node_labels, node)
    x = if is_last, do: "└─", else: "├─"
    IO.puts("#{prefix}#{x} #{node_str}")

    # Process children
    seen = MapSet.put(seen, node)

    for child <- children do
      next_prefix = if is_last, do: prefix <> "   ", else: prefix <> "│  "

      if child not in seen,
        do: plot_graph(node_labels, child, adj_list, next_prefix, seen, child == last_child)
    end
  end
end
