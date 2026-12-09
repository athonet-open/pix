defmodule Pix.DockerAccess do
  @moduledoc false

  # The proxy forwards TCP to the Docker socket of the host, on the `bridge` network, where the RUN
  # instructions with Docker access reach it by its IP. Its shell waits for the end of its stdin,
  # which a port of pix holds: however pix ends, stdin closes, the proxy stops and `--rm` removes it.
  # The gateway of the `bridge` network, read from the endpoint of the proxy, is where the RUN reaches
  # the ports that the containers it starts publish on the host.

  @image "docker.io/alpine/socat:1.8.1.3@sha256:0e7fa20211dba39c1759e602901c4b0121a17ab626cdce7f2c001ad73a5f6771"
  @proxy_port 2375
  @docker_socket "/var/run/docker.sock"
  @host_env "PIX_DOCKER_ACCESS_HOST"
  @gateway_env "PIX_DOCKER_ACCESS_GATEWAY"
  @drivers ["docker", "docker-container"]

  @doc """
  Starts the Docker access proxy, calls `fun` with the build options and the environment that give
  the Docker access secret to `docker buildx build`, and removes the proxy.

  `stages` are the stages with Docker access that the run builds.
  """
  @spec with_proxy([String.t()], (Pix.Docker.opts(), Pix.Docker.envs() -> result)) :: result when result: var
  def with_proxy(stages, fun) do
    assert_builder_driver!(stages)

    id = Pix.Helper.uuid()
    name = "pix-docker-access-#{id}"
    Pix.Report.info("\nStarting the Docker access proxy #{name} for the stages #{inspect(stages)}\n")

    port = start_proxy(name, id)

    try do
      {ip, gateway} = await_proxy(port, name)

      secret_opts = [
        {:secret, "id=#{Pix.Pipeline.SDK.docker_access_secret_id()},env=#{@host_env}"},
        {:secret, "id=#{Pix.Pipeline.SDK.docker_gateway_secret_id()},env=#{@gateway_env}"}
      ]

      fun.(secret_opts, [{@host_env, "tcp://#{ip}:#{@proxy_port}"}, {@gateway_env, gateway}])
    after
      stop_proxy(port, name)
    end
  end

  @spec assert_builder_driver!([String.t()]) :: :ok
  defp assert_builder_driver!(stages) do
    builder = builder_opt(Pix.Env.pix_docker_build_opts()) || Pix.Docker.buildx_builder()
    builder_args = if builder, do: ["--builder", builder], else: []

    inspect =
      case System.cmd("docker", ["buildx", "inspect" | builder_args], stderr_to_stdout: true) do
        {inspect, 0} ->
          inspect

        {output, _status} ->
          raise Pix.Error,
                "The stages #{inspect(stages)} need Docker access, and pix cannot inspect the builder:\n\n#{output}\n"
      end

    [_, name] = Regex.run(~r/^Name:\s+(\S+)$/m, inspect)
    [_, driver] = Regex.run(~r/^Driver:\s+(\S+)$/m, inspect)

    if driver not in @drivers do
      raise Pix.Error,
            "The stages #{inspect(stages)} need Docker access, which needs a builder with the docker driver, " <>
              "or with the docker-container driver on the Docker daemon of the host.\n" <>
              "The builder #{inspect(name)} has the driver #{inspect(driver)}.\n"
    end

    :ok
  end

  # The builder that `PIX_DOCKER_BUILD_OPTS` selects.
  @spec builder_opt(OptionParser.argv()) :: String.t() | nil
  defp builder_opt(["--builder", builder | _]), do: builder
  defp builder_opt(["--builder=" <> builder | _]), do: builder
  defp builder_opt([_ | rest]), do: builder_opt(rest)
  defp builder_opt([]), do: nil

  @spec start_proxy(String.t(), String.t()) :: port()
  defp start_proxy(name, id) do
    args =
      ~w[run --interactive --rm --quiet --network bridge] ++
        ["--name", name, "--label", "pix.docker-access=#{id}"] ++
        ["--volume", "#{@docker_socket}:#{@docker_socket}", "--entrypoint", "sh", @image] ++
        [
          "-c",
          "socat TCP-LISTEN:#{@proxy_port},fork,reuseaddr UNIX-CONNECT:#{@docker_socket} & cat >/dev/null; kill $!"
        ]

    Pix.Report.debug("docker #{inspect(args, limit: :infinity)}\n")
    Port.open({:spawn_executable, System.find_executable("docker")}, [:binary, :exit_status, args: args])
  end

  # Waits until the proxy runs, and returns its IP and the gateway of the bridge network.
  @spec await_proxy(port(), String.t()) :: {ip :: String.t(), gateway :: String.t()}
  defp await_proxy(port, name) do
    receive do
      {^port, {:exit_status, status}} ->
        raise Pix.Error, "The Docker access proxy #{name} stopped with the exit status #{status}\n"
    after
      100 ->
        bridge = ".NetworkSettings.Networks.bridge"
        format = "{{.State.Running}} {{#{bridge}.IPAddress}} {{#{bridge}.Gateway}}"

        with {output, 0} <- System.cmd("docker", ["inspect", "--format", format, name], stderr_to_stdout: true),
             ["true", ip, gateway] <- String.split(output) do
          {ip, gateway}
        else
          _ -> await_proxy(port, name)
        end
    end
  end

  @spec stop_proxy(port(), String.t()) :: :ok
  defp stop_proxy(port, name) do
    if Port.info(port), do: Port.close(port)
    {_, _} = System.cmd("docker", ["rm", "--force", name], stderr_to_stdout: true)
    :ok
  end
end
