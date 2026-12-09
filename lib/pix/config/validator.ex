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
    prefix = "pipeline #{inspect(name)}"

    unknown_keys_errors(prefix, pipeline, [:from, :default_args, :default_targets]) ++
      source_errors(prefix, Map.fetch(pipeline, :from)) ++
      default_args_errors(prefix, Map.get(pipeline, :default_args, %{})) ++
      default_targets_errors(prefix, Map.get(pipeline, :default_targets, []))
  end

  defp pipeline_errors(name, _pipeline), do: ["pipeline #{inspect(name)} must be a map"]

  @spec source_errors(String.t(), {:ok, term()} | :error) :: [String.t()]
  defp source_errors(prefix, :error), do: ["#{prefix}: missing required key :from"]

  defp source_errors(prefix, {:ok, %{path: _} = source}),
    do: source_keys_errors("#{prefix} from", source, [:path], [:sub_dir])

  defp source_errors(prefix, {:ok, %{git: _} = source}),
    do: source_keys_errors("#{prefix} from", source, [:git, :ref], [:sub_dir])

  defp source_errors(prefix, {:ok, _source}), do: ["#{prefix}: :from must be a map with either :path or :git"]

  @spec source_keys_errors(String.t(), map(), [atom()], [atom()]) :: [String.t()]
  defp source_keys_errors(prefix, source, required, optional) do
    missing = for key <- required, not is_map_key(source, key), do: "#{prefix}: missing required key #{inspect(key)}"

    not_string =
      for {key, value} <- Enum.sort(source), key in (required ++ optional), not is_binary(value) do
        "#{prefix}: #{inspect(key)} must be a string"
      end

    missing ++ unknown_keys_errors(prefix, source, required ++ optional) ++ not_string
  end

  @spec default_args_errors(String.t(), term()) :: [String.t()]
  defp default_args_errors(prefix, args) do
    if is_map(args) and Enum.all?(args, fn {name, value} -> is_binary(name) and arg_value?(value) end) do
      []
    else
      ["#{prefix}: :default_args must be a map of strings to strings, numbers or booleans"]
    end
  end

  defp arg_value?(value), do: is_binary(value) or is_number(value) or is_boolean(value)

  @spec default_targets_errors(String.t(), term()) :: [String.t()]
  defp default_targets_errors(prefix, targets) do
    if is_list(targets) and Enum.all?(targets, &is_binary/1) do
      []
    else
      ["#{prefix}: :default_targets must be a list of strings"]
    end
  end

  @spec unknown_keys_errors(String.t(), map(), [atom()]) :: [String.t()]
  defp unknown_keys_errors(prefix, map, allowed) do
    for key <- map |> Map.keys() |> Enum.sort(), key not in allowed, do: "#{prefix}: unknown key #{inspect(key)}"
  end
end
