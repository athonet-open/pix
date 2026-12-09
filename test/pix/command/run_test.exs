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
    assert option_values(tag_argv, "--target") == ["app.build"]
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
    assert option_values(save_argv, "--target") == ["app.build"]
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

  describe "Docker access" do
    @describetag fixture: "docker_access"

    @docker_access_secrets ["pix_docker_access=tcp://172.17.0.9:2375", "pix_docker_gateway=172.17.0.1"]

    test "starts the proxy for a target that depends on a stage with Docker access, waits until it runs, and removes it" do
      assert {:ok, stdout, _stderr} = pix(["run", "svc"])

      assert stdout =~ ~s(Starting the Docker access proxy pix-docker-access-)
      assert stdout =~ ~s(for the stages ["svc.services"]\n)

      assert [proxy_argv] = docker_run_calls()

      assert ["--interactive", "--rm", "--quiet", "--network", "bridge", "--name", "pix-docker-access-" <> id | _] =
               proxy_argv

      assert option_values(proxy_argv, "--label") == ["pix.docker-access=#{id}"]
      assert option_values(proxy_argv, "--volume") == ["/var/run/docker.sock:/var/run/docker.sock"]

      assert [first_inspect, second_inspect] = for(["inspect" | args] <- docker_calls(), do: args)
      assert first_inspect == second_inspect
      assert List.last(first_inspect) == "pix-docker-access-#{id}"

      assert [argv] = docker_build_calls()
      assert option_values(argv, "--secret") == [
               "id=pix_docker_access,env=PIX_DOCKER_ACCESS_HOST",
               "id=pix_docker_gateway,env=PIX_DOCKER_ACCESS_GATEWAY"
             ]

      assert docker_build_secrets() == @docker_access_secrets

      assert dockerfile(argv) =~
               ~s(RUN --mount="type=secret,id=pix_docker_access,env=DOCKER_HOST" ) <>
                 ~s(--mount="type=secret,id=pix_docker_gateway,env=PIX_DOCKER_GATEWAY" docker run --rm)

      assert ["rm", "--force", "pix-docker-access-#{id}"] in docker_calls()
    end

    test "starts the proxy for a target that mounts a stage with Docker access in a RUN" do
      assert {:ok, stdout, _stderr} = pix(["run", "--target", "svc.report", "svc"])

      assert stdout =~ ~s(for the stages ["svc.services"]\n)
      assert docker_build_secrets() == @docker_access_secrets
    end

    test "starts no proxy for targets without Docker access" do
      assert {:ok, _stdout, _stderr} = pix(["run", "--target", "svc.lint", "svc"])

      assert [argv] = docker_build_calls()
      assert option_values(argv, "--secret") == []
      assert docker_run_calls() == []
      refute Enum.any?(docker_calls(), &match?(["buildx", "inspect" | _], &1))
    end

    test "gives Docker access to the builds of --tag and --save, and to docker buildx debug" do
      save_path = Path.join(System.fetch_env!("TMPDIR"), "image.tar")

      assert {:ok, _stdout, _stderr} =
               pix(["run", "--target", "svc.test", "--tag", "svc:test", "--save", save_path, "svc"])

      assert [_run_argv, _save_argv, _tag_argv] = docker_build_calls()
      assert docker_build_secrets() == Enum.concat(List.duplicate(@docker_access_secrets, 3))
      assert [_proxy_argv] = docker_run_calls()

      File.rm!(System.fetch_env!("FAKE_DOCKER_LOG") <> ".secrets")
      System.put_env("PIX_DOCKER_BUILDX_DEBUG", "true")

      assert {:ok, _stdout, _stderr} = pix(["run", "svc"])
      assert docker_build_secrets() == @docker_access_secrets
    end

    test "removes the proxy when the build fails" do
      set_docker_exit_status(42)

      assert {%Pix.Error{exit_status: 42}, _stdout, _stderr} = pix(["run", "svc"])

      assert [proxy_argv] = docker_run_calls()
      [name] = option_values(proxy_argv, "--name")
      assert ["rm", "--force", name] in docker_calls()
    end

    test "fails when the proxy stops before it runs" do
      set_docker_exit_status(125, :proxy)

      assert {%Pix.Error{message: message}, _stdout, _stderr} = pix(["run", "svc"])
      assert message =~ ~r/\AThe Docker access proxy pix-docker-access-\S+ stopped with the exit status 125\n\z/
      assert docker_build_calls() == []
    end

    test "inspects the builder that PIX_DOCKER_BUILD_OPTS or PIX_DOCKER_BUILDKIT_VERSION selects" do
      set_docker_mode(:existing_builder)

      for {name, value, builder} <- [
            {"PIX_DOCKER_BUILD_OPTS", "--progress=plain --builder=ci", "ci"},
            {"PIX_DOCKER_BUILD_OPTS", "--builder ci", "ci"},
            {"PIX_DOCKER_BUILDKIT_VERSION", "v0.99.0", "pix-buildkit-v0.99.0-"}
          ] do
        System.put_env(name, value)
        assert {:ok, _stdout, _stderr} = pix(["run", "svc"])
        System.delete_env(name)

        inspect_calls = for ["buildx", "inspect" | args] <- docker_calls(), do: args
        assert List.last(inspect_calls) == ["--builder", builder]
      end
    end

    test "fails for a builder that docker buildx inspect does not find" do
      System.put_env("PIX_DOCKER_BUILD_OPTS", "--builder missing")

      assert {%Pix.Error{message: message}, _stdout, _stderr} = pix(["run", "svc"])

      assert message ==
               ~s(The stages ["svc.services"] need Docker access, and pix cannot inspect the builder:\n\n) <>
                 ~s(ERROR: no builder "missing" found\n\n)

      assert docker_run_calls() == []
    end

    test "fails for a builder that is not on the Docker daemon of the host" do
      set_buildx_driver("remote")

      assert {%Pix.Error{message: message}, _stdout, _stderr} = pix(["run", "svc"])

      assert message ==
               ~s(The stages ["svc.services"] need Docker access, which needs a builder with the docker driver, ) <>
                 "or with the docker-container driver on the Docker daemon of the host.\n" <>
                 ~s(The builder "default" has the driver "remote".\n)

      assert docker_run_calls() == []
      assert docker_build_calls() == []
    end
  end
end
