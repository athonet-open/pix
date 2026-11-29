defmodule Pix.Config.Validator do
  @moduledoc false

  @spec errors(term()) :: [String.t()]
  def errors(%{pipelines: pipelines} = pix_exs) when is_map(pipelines) do
    unknown_keys_errors("project", pix_exs, [:pipelines]) ++
      Enum.flat_map(Enum.sort(pipelines), fn {name, pipeline} -> pipeline_errors(name, pipeline) end)
  end

  def errors(_), do: ["project/0 must return a map with a :pipelines map"]

  @spec pipeline_errors(term(), term()) :: [String.t()]
  defp pipeline_errors(name, _pipeline) when not is_binary(name),
    do: ["pipeline name #{inspect(name)} must be a string"]

  defp pipeline_errors(name, pipeline) when is_map(pipeline) do
    ctx = "pipeline #{inspect(name)}"

    unknown_keys_errors(ctx, pipeline, [:from, :default_args, :default_targets]) ++
      from_errors(ctx, Map.fetch(pipeline, :from)) ++
      default_args_errors(ctx, Map.get(pipeline, :default_args, %{})) ++
      default_targets_errors(ctx, Map.get(pipeline, :default_targets, []))
  end

  defp pipeline_errors(name, _pipeline), do: ["pipeline #{inspect(name)} must be a map"]

  @spec from_errors(String.t(), {:ok, term()} | :error) :: [String.t()]
  defp from_errors(ctx, :error), do: ["#{ctx}: missing required key :from"]
  defp from_errors(ctx, {:ok, %{path: _} = from}), do: from_keys_errors("#{ctx} from", from, [:path], [:sub_dir])
  defp from_errors(ctx, {:ok, %{git: _} = from}), do: from_keys_errors("#{ctx} from", from, [:git, :ref], [:sub_dir])
  defp from_errors(ctx, {:ok, _from}), do: ["#{ctx}: :from must be a map with either :path or :git"]

  @spec from_keys_errors(String.t(), map(), [atom()], [atom()]) :: [String.t()]
  defp from_keys_errors(ctx, from, required, optional) do
    missing = for key <- required, not is_map_key(from, key), do: "#{ctx}: missing required key #{inspect(key)}"

    not_string =
      for {key, value} <- Enum.sort(from), key in (required ++ optional), not is_binary(value) do
        "#{ctx}: #{inspect(key)} must be a string"
      end

    missing ++ unknown_keys_errors(ctx, from, required ++ optional) ++ not_string
  end

  @spec default_args_errors(String.t(), term()) :: [String.t()]
  defp default_args_errors(ctx, args) do
    if is_map(args) and Enum.all?(args, fn {name, value} -> is_binary(name) and is_binary(value) end) do
      []
    else
      ["#{ctx}: :default_args must be a map of strings to strings"]
    end
  end

  @spec default_targets_errors(String.t(), term()) :: [String.t()]
  defp default_targets_errors(ctx, targets) do
    if is_list(targets) and Enum.all?(targets, &is_binary/1) do
      []
    else
      ["#{ctx}: :default_targets must be a list of strings"]
    end
  end

  @spec unknown_keys_errors(String.t(), map(), [atom()]) :: [String.t()]
  defp unknown_keys_errors(ctx, map, allowed) do
    for key <- map |> Map.keys() |> Enum.sort(), key not in allowed, do: "#{ctx}: unknown key #{inspect(key)}"
  end
end
