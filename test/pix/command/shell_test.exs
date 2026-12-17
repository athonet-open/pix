defmodule Pix.Command.ShellTest do
  use Pix.CommandCase

  @moduletag fixture: "project"

  test "builds and runs the shell from its default target" do
    assert {:ok, _stdout, _stderr} = pix(["shell", "app"])

    assert [build_argv] = docker_build_calls()
    assert option_values(build_argv, "--target") == ["app.shell"]
    assert "--load" in build_argv
    assert option_values(build_argv, "--tag") == ["pix/project/app/shell"]
    assert dockerfile(build_argv) =~ "FROM app.base AS app.shell\n"

    assert [run_argv] = docker_run_calls()
    assert List.last(run_argv) == "pix/project/app/shell"
  end

  test "builds the shell from the selected target" do
    assert {:ok, _stdout, _stderr} = pix(["shell", "--target", "app.build", "app"])

    assert [build_argv] = docker_build_calls()
    assert dockerfile(build_argv) =~ "FROM app.build AS app.shell\n"
  end

  test "fails for an unknown target with the available shell targets" do
    assert {%Pix.Error{message: message}, _stdout, _stderr} = pix(["shell", "--target", "missing", "app"])

    assert message ==
             "Pipeline app does not define a missing target\n" <>
               ~s(Available shell targets ["app.test", "app.build", "app.base"]\n)
  end

  @tag fixture: "run_spec"
  test "fails when the pipeline definition does not provide a shell" do
    assert {%Pix.Error{message: "Pipeline app does not provide a shell\n"}, _stdout, _stderr} = pix(["shell", "app"])
  end

  test "passes host mounts and a one-off command to docker run" do
    assert {:ok, _stdout, _stderr} = pix(["shell", "--host", "app", "echo", "hello"])

    assert [run_argv] = docker_run_calls()
    cwd = File.cwd!()
    assert option_values(run_argv, "--network") == ["host"]
    assert "#{cwd}:#{cwd}" in option_values(run_argv, "--volume")
    assert option_values(run_argv, "--workdir") == [cwd]
    assert Enum.take(run_argv, -3) == ["pix/project/app/shell", "echo", "hello"]
  end

  test "passes the host user and group from PIX_HOST_USERID and PIX_HOST_GROUPID when they are set" do
    System.put_env(%{"PIX_HOST_USERID" => "4242", "PIX_HOST_GROUPID" => "4343"})

    assert {:ok, _stdout, _stderr} = pix(["shell", "--host", "app"])

    assert [build_argv] = docker_build_calls()
    assert "PIX_HOST_USERID=4242" in option_values(build_argv, "--build-arg")
    assert "PIX_HOST_GROUPID=4343" in option_values(build_argv, "--build-arg")

    assert [run_argv] = docker_run_calls()
    assert "PIX_HOST_USERID=4242" in option_values(run_argv, "--env")
    assert "PIX_HOST_GROUPID=4343" in option_values(run_argv, "--env")
  end

  test "allocates a TTY outside CI, except for a one-off command" do
    System.delete_env("CI")
    System.put_env(%{"PIX_DISABLE_UPGRADE_CHECK" => "true", "PIX_DISABLE_CACHE_CHECK" => "true"})
    write_user_settings("%{}")

    assert {:ok, _stdout, _stderr} = pix(["shell", "app"])
    assert {:ok, _stdout, _stderr} = pix(["shell", "app", "echo", "hello"])

    assert [shell_argv, one_off_argv] = docker_run_calls()
    assert "--tty" in shell_argv
    refute "--tty" in one_off_argv
  end

  test "passes --arg to the shell build and --ssh keys to docker run" do
    [ssh_key, bare_ssh_key] = for name <- ~w(id_ed25519 id_rsa), do: Path.join(System.fetch_env!("TMPDIR"), name)
    for key <- [ssh_key, bare_ssh_key], do: File.write!(key, "fake-key")

    assert {:ok, _stdout, _stderr} =
             pix(["shell", "--arg", "GREETING=from-cli", "--ssh", "default=#{ssh_key}", "--ssh", bare_ssh_key, "app"])

    # docker uses the last value of a repeated --build-arg
    assert [build_argv] = docker_build_calls()

    assert build_argv
           |> option_values("--build-arg")
           |> Enum.filter(&String.starts_with?(&1, "GREETING="))
           |> List.last() ==
             "GREETING=from-cli"

    assert [run_argv] = docker_run_calls()
    assert "#{ssh_key}:/pix/ssh/id_ed25519:ro" in option_values(run_argv, "--volume")
    assert "#{bare_ssh_key}:/pix/ssh/id_rsa:ro" in option_values(run_argv, "--volume")
    assert Enum.any?(option_values(run_argv, "--env"), &String.starts_with?(&1, "GIT_SSH_COMMAND=ssh "))
  end

  test "--ssh default forwards the SSH agent socket only when SSH_AUTH_SOCK is set, and ignores empty key paths" do
    System.put_env("PIX_HOST_OS", "Linux")
    System.put_env("SSH_AUTH_SOCK", "/tmp/agent.sock")
    assert {:ok, _stdout, _stderr} = pix(["shell", "--ssh", "default", "--ssh", "id=", "app"])

    System.delete_env("SSH_AUTH_SOCK")
    assert {:ok, stdout, _stderr} = pix(["shell", "--ssh", "default", "app"])
    assert stdout =~ "SSH socket NOT forwarded\n"

    assert [forward_argv, no_forward_argv] = docker_run_calls()
    assert "/tmp/agent.sock:/tmp/agent.sock" in option_values(forward_argv, "--volume")
    assert "SSH_AUTH_SOCK=/tmp/agent.sock" in option_values(forward_argv, "--env")
    refute Enum.any?(option_values(forward_argv, "--env"), &String.starts_with?(&1, "GIT_SSH_COMMAND="))
    refute Enum.any?(option_values(no_forward_argv, "--env"), &String.starts_with?(&1, "SSH_AUTH_SOCK="))
  end

  test "--ssh default forwards the Docker Desktop SSH agent socket on a Darwin host" do
    System.put_env("PIX_HOST_OS", "Darwin")
    System.put_env("SSH_AUTH_SOCK", "/tmp/agent.sock")

    assert {:ok, _stdout, _stderr} = pix(["shell", "--ssh", "default", "app"])

    assert [run_argv] = docker_run_calls()
    socket = "/run/host-services/ssh-auth.sock"
    assert "#{socket}:#{socket}" in option_values(run_argv, "--volume")
    assert "SSH_AUTH_SOCK=#{socket}" in option_values(run_argv, "--env")
  end

  test "stops with the exit status of a failed shell build" do
    set_docker_exit_status(42)

    assert {%Pix.Error{exit_status: 42, message: nil}, _stdout, _stderr} = pix(["shell", "app"])
    assert docker_run_calls() == []
  end

  test "stops with the exit status of a failed docker run" do
    set_docker_exit_status(43, :run)

    assert {%Pix.Error{exit_status: 43, message: nil}, _stdout, _stderr} = pix(["shell", "app"])
    assert [_run_argv] = docker_run_calls()
  end

  test "fails without a pipeline" do
    assert {%Pix.Error{message: "'shell' command requires a pipeline\n"}, _stdout, _stderr} = pix(["shell"])
  end

  describe "Docker access" do
    @describetag fixture: "docker_access"

    test "builds the shell image with the proxy, and removes the proxy before the shell starts" do
      assert {:ok, _stdout, _stderr} = pix(["shell", "svc"])

      assert [build_argv] = docker_build_calls()
      assert option_values(build_argv, "--secret") == [
               "id=pix_docker_access,env=PIX_DOCKER_ACCESS_HOST",
               "id=pix_docker_gateway,env=PIX_DOCKER_ACCESS_GATEWAY"
             ]

      assert docker_build_secrets() == ["pix_docker_access=tcp://172.17.0.9:2375", "pix_docker_gateway=172.17.0.1"]

      assert [proxy_argv, shell_argv] = docker_run_calls()
      [proxy_name] = option_values(proxy_argv, "--name")
      assert List.last(shell_argv) == "pix/project/svc/shell"

      calls = docker_calls()
      remove_index = Enum.find_index(calls, &(&1 == ["rm", "--force", proxy_name]))
      shell_index = Enum.find_index(calls, &(&1 == ["run" | shell_argv]))
      assert remove_index < shell_index
    end

    test "builds the shell image without the proxy from a target without Docker access" do
      assert {:ok, _stdout, _stderr} = pix(["shell", "--target", "svc.lint", "svc"])

      assert [build_argv] = docker_build_calls()
      assert option_values(build_argv, "--secret") == []
      assert [_shell_argv] = docker_run_calls()
    end
  end
end
