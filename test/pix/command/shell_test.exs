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
    ssh_key = Path.join(System.fetch_env!("TMPDIR"), "id_ed25519")
    File.write!(ssh_key, "fake-key")

    assert {:ok, _stdout, _stderr} = pix(["shell", "--arg", "GREETING=from-cli", "--ssh", "default=#{ssh_key}", "app"])

    # docker uses the last value of a repeated --build-arg
    assert [build_argv] = docker_build_calls()

    assert build_argv
           |> option_values("--build-arg")
           |> Enum.filter(&String.starts_with?(&1, "GREETING="))
           |> List.last() ==
             "GREETING=from-cli"

    assert [run_argv] = docker_run_calls()
    assert "#{ssh_key}:/pix/ssh/id_ed25519:ro" in option_values(run_argv, "--volume")
    assert Enum.any?(option_values(run_argv, "--env"), &String.starts_with?(&1, "GIT_SSH_COMMAND=ssh "))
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

  test "requires a pipeline argument" do
    assert {%Pix.Error{message: "'shell' command accept exactly one pipeline but got []\n"}, _stdout, _stderr} =
             pix(["shell"])
  end
end
