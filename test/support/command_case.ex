defmodule Pix.CommandCase do
  @moduledoc """
  Case template for tests that run pix commands with `Pix.cli/1`.

  Each test runs in this environment:

    * cwd is a temporary copy of the fixture project that the `:fixture` tag names
      (a directory in `test/fixtures`), or an empty temporary directory;
    * `HOME` and `TMPDIR` are temporary directories;
    * `CI=true`, no `PIX_*` variables, and `PIX_FORCE_PLATFORM_ARCH=amd64`;
    * git does not read its global and system configuration;
    * the fake `docker` and `mix` (`test/support/bin`) are first on `PATH`, with their default behaviour;
    * the `:pix` `:github_api_url` application env is an unreachable URL, see `serve_github_tags/1`.

  The case template restores cwd, the environment and the pix `:persistent_term` state after the test.
  Command tests are not async, because cwd and the environment are global to the VM.
  """

  use ExUnit.CaseTemplate

  import ExUnit.Assertions
  import ExUnit.CaptureIO

  @fixtures_dir Path.expand("../fixtures", __DIR__)
  @fake_bin_dir Path.expand("bin", __DIR__)

  using do
    quote do
      import Pix.CommandCase
    end
  end

  setup context do
    cwd = File.cwd!()
    env = System.get_env()
    persistent_terms = pix_persistent_terms()

    root_dir = Path.join(System.tmp_dir!(), "pix_test_#{System.unique_integer([:positive])}")
    project_dir = Path.join(root_dir, "project")
    home_dir = Path.join(root_dir, "home")
    tmp_dir = Path.join(root_dir, "tmp")

    Enum.each([project_dir, home_dir, tmp_dir], &File.mkdir_p!/1)

    if fixture = context[:fixture] do
      File.cp_r!(Path.join(@fixtures_dir, fixture), project_dir)
    end

    on_exit(fn ->
      File.cd!(cwd)
      restore_env(env)
      Application.delete_env(:pix, :github_api_url)
      restore_pix_persistent_terms(persistent_terms)
      File.rm_rf!(root_dir)
    end)

    for {name, _} <- env, String.starts_with?(name, "PIX_"), do: System.delete_env(name)
    System.delete_env("FAKE_DOCKER_EXIT_STATUS")
    System.delete_env("FAKE_DOCKER_RUN_EXIT_STATUS")
    System.delete_env("FAKE_DOCKER_PROXY_EXIT_STATUS")
    System.delete_env("FAKE_DOCKER_BUILDX_DRIVER")
    System.delete_env("FAKE_DOCKER_MODE")
    System.delete_env("FAKE_MIX_EXIT_STATUS")

    System.put_env(%{
      "CI" => "true",
      "PIX_FORCE_PLATFORM_ARCH" => "amd64",
      "HOME" => home_dir,
      "TMPDIR" => tmp_dir,
      "GIT_CONFIG_NOSYSTEM" => "1",
      "GIT_CONFIG_GLOBAL" => "/dev/null",
      "PATH" => "#{@fake_bin_dir}:#{System.get_env("PATH")}",
      "FAKE_DOCKER_LOG" => Path.join(root_dir, "docker.log"),
      "FAKE_MIX_LOG" => Path.join(root_dir, "mix.log")
    })

    Application.put_env(:pix, :github_api_url, "http://127.0.0.1:1")

    File.cd!(project_dir)

    :ok
  end

  @doc """
  Runs the pix command `argv` with `Pix.cli/1`.

  Returns `{result, stdout, stderr}`, where `result` is `:ok` or the `Pix.Error` that the command raised.
  The output has no ANSI escape sequences.
  """
  @spec pix(OptionParser.argv()) :: {:ok | Pix.Error.t(), stdout :: String.t(), stderr :: String.t()}
  def pix(argv) do
    ansi_enabled = Application.get_env(:elixir, :ansi_enabled)
    Application.put_env(:elixir, :ansi_enabled, false)

    try do
      {{result, stdout}, stderr} =
        with_io(:stderr, fn ->
          with_io(fn ->
            try do
              Pix.cli(argv)
            rescue
              e in Pix.Error -> e
            end
          end)
        end)

      {result, stdout, stderr}
    after
      Application.put_env(:elixir, :ansi_enabled, ansi_enabled)
    end
  end

  @doc "Asserts that the pix command `command` without a pipeline fails because it requires exactly one pipeline."
  @spec assert_one_pipeline_required(String.t()) :: true
  def assert_one_pipeline_required(command) do
    assert {%Pix.Error{message: message}, _stdout, _stderr} = pix([command])
    assert message == "'#{command}' command accepts exactly one pipeline but got []\n"
  end

  @doc """
  Sets the exit status of the fake `docker buildx build` and `docker run` calls (`:all`),
  of the fake `docker run` calls only (`:run`), or of the fake Docker access proxy, which then exits at once (`:proxy`).
  """
  @spec set_docker_exit_status(non_neg_integer(), :all | :run | :proxy) :: :ok
  def set_docker_exit_status(status, command \\ :all)
  def set_docker_exit_status(status, :all), do: System.put_env("FAKE_DOCKER_EXIT_STATUS", to_string(status))
  def set_docker_exit_status(status, :run), do: System.put_env("FAKE_DOCKER_RUN_EXIT_STATUS", to_string(status))
  def set_docker_exit_status(status, :proxy), do: System.put_env("FAKE_DOCKER_PROXY_EXIT_STATUS", to_string(status))

  @doc "Sets the driver that the fake `docker buildx inspect` reports."
  @spec set_buildx_driver(String.t()) :: :ok
  def set_buildx_driver(driver), do: System.put_env("FAKE_DOCKER_BUILDX_DRIVER", driver)

  @doc "Returns the `<id>=<value>` of each secret that the fake `docker buildx build` calls got, in call order."
  @spec docker_build_secrets() :: [String.t()]
  def docker_build_secrets do
    case File.read(System.fetch_env!("FAKE_DOCKER_LOG") <> ".secrets") do
      {:ok, secrets} -> String.split(secrets, "\n", trim: true)
      {:error, :enoent} -> []
    end
  end

  @doc """
  Sets the docker installation that the fake `docker` simulates:

    * `:no_docker` - `docker info` fails;
    * `:no_buildx` - `docker info` reports no buildx plugin;
    * `:existing_builder` - `docker buildx inspect` finds the builder.
  """
  @spec set_docker_mode(:no_docker | :no_buildx | :existing_builder) :: :ok
  def set_docker_mode(mode), do: System.put_env("FAKE_DOCKER_MODE", to_string(mode))

  @doc "Writes `settings` (the Elixir source of a settings map) to the user settings file in `HOME`."
  @spec write_user_settings(String.t()) :: :ok
  def write_user_settings(settings) do
    path = Path.join(System.fetch_env!("HOME"), ".config/pix/settings.exs")
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, settings)
  end

  @doc "Writes `.pix.exs` with a project manifest whose `project/0` returns `project` (the Elixir source of a map)."
  @spec write_pix_exs(String.t()) :: :ok
  def write_pix_exs(project) do
    File.write!(".pix.exs", """
    defmodule Test.Project do
      use Pix.Project

      @impl true
      def project, do: #{project}
    end
    """)
  end

  @doc """
  Creates a git repository in `TMPDIR` with a commit of `files` (a map of relative path to content) on the branch `main`.

  Returns the `file://` URI of the repository.
  """
  @spec create_git_repo(%{Path.t() => iodata()}) :: String.t()
  def create_git_repo(files) do
    repo_dir = Path.join(System.fetch_env!("TMPDIR"), "git_repo_#{System.unique_integer([:positive])}")
    File.mkdir_p!(repo_dir)
    git!(repo_dir, ["init", "--initial-branch", "main"])
    commit!(repo_dir, files)
    "file://#{repo_dir}"
  end

  @doc """
  Writes `files` (a map of relative path to content) to the git repository `repo` (a `file://` URI),
  and commits them on the current branch.

  Returns the commit SHA.
  """
  @spec git_commit(String.t(), %{Path.t() => iodata()}) :: String.t()
  def git_commit("file://" <> repo_dir, files), do: commit!(repo_dir, files)

  @spec commit!(Path.t(), %{Path.t() => iodata()}) :: String.t()
  defp commit!(repo_dir, files) do
    for {path, content} <- files do
      path = Path.join(repo_dir, path)
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, content)
    end

    git!(repo_dir, ["add", "--all"])
    git!(repo_dir, ["-c", "user.name=pix", "-c", "user.email=pix@example.com", "commit", "--message", "commit"])
    git_head(repo_dir)
  end

  @doc "Returns the SHA of the HEAD commit of the git working tree in `dir`."
  @spec git_head(Path.t()) :: String.t()
  def git_head(dir), do: dir |> git!(["rev-parse", "HEAD"]) |> String.trim()

  @doc "Creates the tag `tag` at the current commit of the git repository `repo` (a `file://` URI)."
  @spec git_tag(String.t(), String.t()) :: :ok
  def git_tag("file://" <> repo_dir, tag) do
    git!(repo_dir, ["tag", tag])
    :ok
  end

  @spec git!(Path.t(), [String.t()]) :: String.t()
  defp git!(repo_dir, args) do
    {output, 0} = System.cmd("git", args, cd: repo_dir, stderr_to_stdout: true)
    output
  end

  @doc "Returns the argv of each fake `docker` call, in call order."
  @spec docker_calls() :: [OptionParser.argv()]
  def docker_calls, do: fake_calls("FAKE_DOCKER_LOG")

  @doc "Returns the argv of each fake `mix` call, in call order."
  @spec mix_calls() :: [OptionParser.argv()]
  def mix_calls, do: fake_calls("FAKE_MIX_LOG")

  @doc "Sets the exit status of the fake `mix` calls."
  @spec set_mix_exit_status(non_neg_integer()) :: :ok
  def set_mix_exit_status(status), do: System.put_env("FAKE_MIX_EXIT_STATUS", to_string(status))

  @doc """
  Starts a local GitHub API that serves `tags` as the body of the athonet-open/pix tags response,
  and sets the `:pix` `:github_api_url` application env to its URL. When `tags` is nil, the response has the HTTP status 404.
  """
  @spec serve_github_tags(iodata() | nil) :: :ok
  def serve_github_tags(tags) do
    root_dir = Path.join(System.fetch_env!("TMPDIR"), "github_api_#{System.unique_integer([:positive])}")
    tags_path = Path.join(root_dir, "repos/athonet-open/pix/tags")
    File.mkdir_p!(Path.dirname(tags_path))
    if tags, do: File.write!(tags_path, tags)

    {:ok, _} = Application.ensure_all_started(:inets)

    {:ok, pid} =
      :inets.start(:httpd,
        port: 0,
        bind_address: {127, 0, 0, 1},
        server_name: ~c"github_api",
        server_root: String.to_charlist(root_dir),
        document_root: String.to_charlist(root_dir)
      )

    ExUnit.Callbacks.on_exit(fn -> :inets.stop(:httpd, pid) end)

    port = :httpd.info(pid) |> Keyword.fetch!(:port)
    Application.put_env(:pix, :github_api_url, "http://127.0.0.1:#{port}")
  end

  @doc """
  Waits until the process of `task` exits.

  The task sends its reply before it exits, so after this call `Task.yield(task, 0)` returns the reply.
  """
  @spec await_task_exit(Task.t()) :: :ok
  def await_task_exit(%Task{pid: pid}) do
    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}, 10_000
    :ok
  end

  @spec fake_calls(String.t()) :: [OptionParser.argv()]
  defp fake_calls(log_env) do
    case File.read(System.fetch_env!(log_env)) do
      {:ok, log} ->
        for call <- String.split(log, "\x1e", trim: true) do
          String.split(call, "\x1f", trim: true)
        end

      {:error, :enoent} ->
        []
    end
  end

  @doc "Returns the argv after `buildx build` of each fake `docker buildx build` call, in call order."
  @spec docker_build_calls() :: [OptionParser.argv()]
  def docker_build_calls do
    for ["buildx", "build" | argv] <- docker_calls(), do: argv
  end

  @doc "Returns the argv after `run` of each fake `docker run` call, in call order."
  @spec docker_run_calls() :: [OptionParser.argv()]
  def docker_run_calls do
    for ["run" | argv] <- docker_calls(), do: argv
  end

  @doc "Returns the content of the Dockerfile that the `--file` option of the `docker buildx build` `argv` names."
  @spec dockerfile(OptionParser.argv()) :: String.t()
  def dockerfile(build_argv) do
    [path] = option_values(build_argv, "--file")
    File.read!(path)
  end

  @doc "Returns the values of each occurrence of `option` (for example `--build-arg`) in `argv`."
  @spec option_values(OptionParser.argv(), String.t()) :: [String.t()]
  def option_values(argv, option) do
    argv
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.flat_map(fn
      [^option, value] -> [value]
      _ -> []
    end)
  end

  @spec restore_env(%{String.t() => String.t()}) :: :ok
  defp restore_env(env) do
    for {name, _} <- System.get_env(), not is_map_key(env, name), do: System.delete_env(name)
    System.put_env(env)
  end

  @spec pix_persistent_terms() :: %{term() => term()}
  defp pix_persistent_terms do
    for {key, value} <- :persistent_term.get(), pix_key?(key), into: %{}, do: {key, value}
  end

  @spec restore_pix_persistent_terms(%{term() => term()}) :: :ok
  defp restore_pix_persistent_terms(persistent_terms) do
    for {key, _} <- pix_persistent_terms(), not is_map_key(persistent_terms, key), do: :persistent_term.erase(key)

    for {key, value} <- persistent_terms, :persistent_term.get(key, make_ref()) !== value do
      :persistent_term.put(key, value)
    end

    :ok
  end

  # Pix modules use `{__MODULE__, key}` as their `:persistent_term` keys.
  @spec pix_key?(term()) :: boolean()
  defp pix_key?({module, _}) when is_atom(module), do: String.starts_with?(Atom.to_string(module), "Elixir.Pix.")
  defp pix_key?(_), do: false
end
