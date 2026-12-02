defmodule Pix.UpgradeCheck do
  @moduledoc false

  @github_user_repo "athonet-open/pix"

  @spec start() :: Task.t() | nil
  def start do
    if enabled?() do
      # coveralls-ignore-next-line
      Task.async(&get_latest_version_from_github/0)
    end
  end

  @spec maybe_notify(Task.t() | nil) :: :ok
  def maybe_notify(nil), do: :ok

  # The notice depends on the timing of the background check.
  # coveralls-ignore-start
  def maybe_notify(%Task{} = task) do
    case Task.yield(task, 0) do
      {:ok, {:ok, latest_version}} ->
        current_version = Application.fetch_env!(:pix, :version)

        if Version.compare(latest_version, current_version) == :gt do
          notify_upgrade(current_version, latest_version)
        end

      _ ->
        Task.shutdown(task, :brutal_kill)
    end

    :ok
  end

  # coveralls-ignore-stop

  @spec get_latest_version_from_github() :: {:ok, String.t()} | {:error, term()} | nil
  def get_latest_version_from_github do
    timeout = 3_000
    github_api_url = Application.get_env(:pix, :github_api_url, "https://api.github.com")
    endpoint_uri = "#{github_api_url}/repos/#{@github_user_repo}/tags?per_page=1"
    headers = [{~c"User-Agent", ~c"pix"}, {~c"Accept", ~c"application/vnd.github+json"}]

    case :httpc.request(:get, {endpoint_uri, headers}, [timeout: timeout], []) do
      {:ok, {{_, 200, _}, _headers, body}} ->
        body = body |> IO.iodata_to_binary() |> Jason.decode!()

        case body do
          [%{"name" => "v" <> latest_tag}] ->
            {:ok, latest_tag}

          _ ->
            {:error, "Failed to parse latest version from GitHub"}
        end

      {:ok, {{_, status, _}, _headers, _body}} ->
        Pix.Report.internal("Upgrade check failed: HTTP #{status}\n")
        nil

      {:error, reason} ->
        Pix.Report.internal("Upgrade check failed: #{inspect(reason)}\n")
        nil
    end
  end

  defp enabled? do
    not Pix.Env.ci?() and System.get_env("PIX_DISABLE_UPGRADE_CHECK") != "true"
  end

  # coveralls-ignore-start
  defp notify_upgrade(current_version, latest_version) do
    Pix.IO.notify_box("Pix upgrade available", [
      "  v#{current_version} → v#{latest_version}",
      "",
      "  Run 'pix upgrade' to update"
    ])
  end

  # coveralls-ignore-stop
end
