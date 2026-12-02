defmodule Pix.Command.RunTest do
  use Pix.CommandCase

  @moduletag fixture: "project"

  @tag_opts ["--target", "app.build", "--tag", "example/app:latest"]

  test "builds the default targets of the pipeline with docker buildx build" do
    assert {:ok, _stdout, _stderr} = pix(["run", "app"])

    assert [argv] = docker_build_calls()
    assert option_values(argv, "--target") == ["app.pipeline"]
    assert option_values(argv, "--platform") == ["linux/amd64"]
    assert option_values(argv, "--build-context") == ["pipeline_ctx=."]
    assert option_values(argv, "--build-arg") == ["GREETING=hello"]
    assert List.last(argv) == "."

    dockerfile = dockerfile(argv)
    assert dockerfile =~ "FROM docker.io/library/alpine:3 AS app.base\n"
    assert dockerfile =~ ~s(FROM scratch AS app.pipeline\nCOPY --from="app.test" /report.xml /report.xml)

    [dockerfile_path] = option_values(argv, "--file")
    assert File.read!(dockerfile_path <> ".dockerignore") == ".git\n_build"
  end

  test "builds the selected target instead of the default targets" do
    assert {:ok, _stdout, _stderr} = pix(["run", "--target", "app.build", "app"])

    assert [argv] = docker_build_calls()
    dockerfile = dockerfile(argv)
    assert dockerfile =~ ~s(FROM scratch AS app.pipeline\nCOPY --from="app.build" /pix.nothing* /)
    refute dockerfile =~ ~s(COPY --from="app.test")
  end

  test "fails when the pipeline has no default targets" do
    assert {%Pix.Error{message: message}, _stdout, _stderr} = pix(["run", "tools"])

    assert message ==
             "The pipeline has no default targets, select a target with --target\n" <>
               ~s(Available run targets ["app.test", "app.build"]\n)
  end

  test "fails for an unknown target and a private stage" do
    for target <- ["missing", "app.base"] do
      assert {%Pix.Error{message: message}, _stdout, _stderr} = pix(["run", "--target", target, "app"])
      assert message == ~s(Unknown target "#{target}"\nAvailable run targets ["app.test", "app.build"]\n)
    end
  end

  test "passes run options and stage cache settings to docker buildx" do
    assert {:ok, _stdout, _stderr} =
             pix([
               "run",
               "--no-cache-filter",
               "app.build",
               "--progress",
               "plain",
               "--secret",
               "id=token,env=TOKEN",
               "--ssh",
               "default",
               "app"
             ])

    assert [argv] = docker_build_calls()
    assert option_values(argv, "--no-cache-filter") |> Enum.sort() == ["app.build", "app.test"]
    assert option_values(argv, "--progress") == ["plain"]
    assert option_values(argv, "--secret") == ["id=token,env=TOKEN"]
    assert option_values(argv, "--ssh") == ["default"]
  end

  test "--arg NAME passes the build arg without a value, for docker to take it from the environment" do
    System.put_env("GREETING", "from env")

    assert {:ok, _stdout, _stderr} = pix(["run", "--arg", "GREETING", "app"])
    assert {:ok, _stdout, _stderr} = pix(["run", "--arg", "GREETING", "--arg", "GREETING=from-cli", "app"])

    assert [from_env_argv, from_cli_argv] = docker_build_calls()
    assert option_values(from_env_argv, "--build-arg") == ["GREETING"]
    # A later --arg NAME=VALUE replaces --arg NAME
    assert option_values(from_cli_argv, "--build-arg") == ["GREETING=from-cli"]
  end

  test "passes --no-cache and omits cache filters" do
    assert {:ok, _stdout, _stderr} = pix(["run", "--no-cache", "app"])

    assert [argv] = docker_build_calls()
    assert "--no-cache" in argv
    assert option_values(argv, "--no-cache-filter") == []
  end

  test "exports and lists output files" do
    assert {:ok, stdout, _stderr} = pix(["run", "--output", "app"])

    assert [argv] = docker_build_calls()
    assert option_values(argv, "--output") == ["type=local,dest=.pipeline/output"]
    assert stdout =~ "Exported pipeline outputs to .pipeline/output:\n- .pipeline/output/exported.txt\n"
  end

  test "tags and loads the selected target" do
    assert {:ok, _stdout, _stderr} = pix(["run" | @tag_opts] ++ ["app"])

    assert [_run_argv, tag_argv] = docker_build_calls()
    # buildx builds the target of the last --target option
    assert List.last(option_values(tag_argv, "--target")) == "app.build"
    assert "--load" in tag_argv
    assert option_values(tag_argv, "--tag") == ["example/app:latest"]
  end

  test "requires a target for --tag and both a target and tag for --save" do
    assert {%Pix.Error{message: "--tag option requires a --target\n"}, _, _} =
             pix(["run", "--tag", "example/app:latest", "app"])

    assert {%Pix.Error{message: "--save option requires both --target and --tag\n"}, _, _} =
             pix(["run", "--save", "image.tar", "app"])
  end

  test "saves the selected target image" do
    save_path = Path.join(System.fetch_env!("TMPDIR"), "image.tar")

    assert {:ok, _stdout, _stderr} = pix(["run" | @tag_opts] ++ ["--save", save_path, "app"])

    assert [_run_argv, save_argv, _tag_argv] = docker_build_calls()
    assert List.last(option_values(save_argv, "--target")) == "app.build"
    assert option_values(save_argv, "--output") == ["type=docker,dest=#{save_path}"]
  end

  test "compresses saved images when the path ends in .gz" do
    save_path = Path.join(System.fetch_env!("TMPDIR"), "image.tar.gz")

    assert {:ok, _stdout, _stderr} = pix(["run" | @tag_opts] ++ ["--save", save_path, "app"])

    assert File.read!(save_path) |> :zlib.gunzip() == "fake-docker-image"
    refute File.exists?(Path.rootname(save_path))
  end

  test "stops with the docker exit status and no message" do
    set_docker_exit_status(42)

    assert {%Pix.Error{exit_status: 42, message: nil}, _stdout, _stderr} = pix(["run", "app"])
  end

  test "fails without a pipeline" do
    assert_one_pipeline_required("run")
  end

  test "sets up and uses the BuildKit builder selected by the environment" do
    System.put_env("PIX_DOCKER_BUILDKIT_VERSION", "v1.2.3")

    assert {:ok, _stdout, _stderr} = pix(["run", "app"])

    assert ~w(buildx create --bootstrap --name pix-buildkit-v1.2.3- --driver docker-container
              --driver-opt image=moby/buildkit:v1.2.3) in docker_calls()

    assert [argv] = docker_build_calls()
    assert option_values(argv, "--builder") == ["pix-buildkit-v1.2.3-"]
  end

  test "reuses an existing BuildKit builder" do
    System.put_env("PIX_DOCKER_BUILDKIT_VERSION", "v1.2.3")
    set_docker_mode(:existing_builder)

    assert {:ok, _stdout, _stderr} = pix(["run", "app"])

    refute Enum.any?(docker_calls(), &match?(["buildx", "create" | _], &1))
    assert [argv] = docker_build_calls()
    assert option_values(argv, "--builder") == ["pix-buildkit-v1.2.3-"]
  end

  test "fails when docker cannot run or has no buildx plugin" do
    set_docker_mode(:no_docker)

    assert {%Pix.Error{message: "Cannot run docker\n\nCannot connect to the Docker daemon\n\n"}, _stdout, _stderr} =
             pix(["run", "app"])

    set_docker_mode(:no_buildx)
    assert {%Pix.Error{message: "buildx plugin not installed\n"}, _stdout, _stderr} = pix(["run", "app"])
    assert docker_build_calls() == []
  end

  test "PIX_DEBUG=true reports the docker commands and the Dockerfile" do
    System.put_env("PIX_DEBUG", "true")

    assert {:ok, stdout, _stderr} = pix(["run", "app"])

    assert stdout =~ ~s(/docker", "buildx", "build", "--target", "app.pipeline")
    assert stdout =~ "FROM docker.io/library/alpine:3 AS app.base\n"
  end

  test "PIX_DOCKER_BUILDX_DEBUG=true builds with docker buildx debug build" do
    System.put_env("PIX_DOCKER_BUILDX_DEBUG", "true")

    assert {:ok, _stdout, _stderr} = pix(["run", "app"])

    assert [argv] = for(["buildx", "debug", "build" | argv] <- docker_calls(), do: argv)
    assert option_values(argv, "--target") == ["app.pipeline"]
    assert docker_build_calls() == []
  end
end
