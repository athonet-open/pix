defmodule Pix.Pipeline.SDKTest do
  use ExUnit.Case, async: true

  import Pix.Pipeline.SDK
  import Pix.Pipeline.SDK.Extra

  describe "dump/1" do
    test "a multistage pipeline definition with parser directives and global args" do
      pipeline =
        pipeline("gohello", directives: ["syntax=docker/dockerfile:1.4", "escape=\\"])
        |> global_arg("GO_IMAGE", "golang:1.23")
        |> global_arg(:VERSION)
        |> stage("build", from: "${GO_IMAGE}", private: true)
        |> copy("hello.go", ".")
        |> run("go build -o hello hello.go")
        |> stage("app", from: "scratch")
        |> copy("hello", ".", from: "build")
        |> cmd(["/hello"])

      assert dump(pipeline) ==
               dockerfile("""
               # syntax=docker/dockerfile:1.4
               # escape=\\
               ARG GO_IMAGE="golang:1.23"
               ARG VERSION
               FROM ${GO_IMAGE} AS build
               COPY hello.go .
               RUN go build -o hello hello.go

               FROM scratch AS app
               COPY --from="build" hello .
               CMD ["/hello"]
               """)
    end

    test "global args without parser directives start the Dockerfile" do
      pipeline = pipeline("p") |> global_arg("VERSION", "1.0") |> stage("app")

      assert dump(pipeline) ==
               dockerfile("""
               ARG VERSION="1.0"
               FROM scratch AS app
               """)
    end
  end

  describe "instructions" do
    test "run/3" do
      for {add_instruction, expected} <- [
            {&run(&1, "make all"), "RUN make all"},
            {&run(&1, ["make", "all"]), ~s(RUN ["make", "all"])},
            {&run(&1, "make", mount: "type=cache,target=/root/.cache", network: "none"),
             ~s(RUN --mount="type=cache,target=/root/.cache" --network="none" make)}
          ] do
        assert instructions(add_instruction) == expected
      end
    end

    test "run/3 with docker: true mounts the Docker access secrets as DOCKER_HOST and PIX_DOCKER_GATEWAY and marks the stage" do
      pipeline =
        pipeline("p")
        |> stage("plain")
        |> run("make", docker: false)
        |> stage("tests")
        |> run("make test", mount: "type=cache,target=/root/.cache", docker: true)

      assert dump(pipeline) ==
               dockerfile("""
               FROM scratch AS plain
               RUN make

               FROM scratch AS tests
               RUN --mount="type=cache,target=/root/.cache" --mount="type=secret,id=pix_docker_access,env=DOCKER_HOST" --mount="type=secret,id=pix_docker_gateway,env=PIX_DOCKER_GATEWAY" make test
               """)

      assert [%{stage: "tests", docker_access: true}, %{stage: "plain", docker_access: false}] = pipeline.stages
    end

    test "cmd/2" do
      assert instructions(&cmd(&1, "nginx -g 'daemon off;'")) == "CMD nginx -g 'daemon off;'"
    end

    test "label/2" do
      assert instructions(&label(&1, [{"version", "1.0"}, {"description", "my app"}])) ==
               ~s(LABEL "version"="1.0" "description"="my app")
    end

    test "expose/2" do
      assert instructions(&expose(&1, "8080/tcp")) == "EXPOSE 8080/tcp"
    end

    test "env/2" do
      assert instructions(&env(&1, [{:MIX_ENV, "prod"}, {"GREETING", "hello world"}])) ==
               ~s(ENV MIX_ENV="prod" GREETING="hello world")
    end

    test "add/4" do
      assert instructions(&add(&1, ["a.txt", "b.txt"], "/opt/", chmod: "644", chown: "app:app")) ==
               ~s(ADD --chmod="644" --chown="app:app" a.txt b.txt /opt/)
    end

    test "copy/4" do
      assert instructions(&copy(&1, ["a.sh", "b.sh"], "/opt/", from: pipeline_ctx(), chmod: "755", chown: "app")) ==
               ~s(COPY --from="pipeline_ctx" --chmod="755" --chown="app" a.sh b.sh /opt/)
    end

    test "entrypoint/2" do
      for {add_instruction, expected} <- [
            {&entrypoint(&1, "/app/start.sh"), "ENTRYPOINT /app/start.sh"},
            {&entrypoint(&1, ["/app/start", "--port", "80"]), ~s(ENTRYPOINT ["/app/start", "--port", "80"])}
          ] do
        assert instructions(add_instruction) == expected
      end
    end

    test "volume/2" do
      for {add_instruction, expected} <- [
            {&volume(&1, "/data"), "VOLUME /data"},
            {&volume(&1, ["/data", "/logs"]), ~s(VOLUME ["/data", "/logs"])}
          ] do
        assert instructions(add_instruction) == expected
      end
    end

    test "user/2" do
      assert instructions(&user(&1, "app:app")) == "USER app:app"
    end

    test "workdir/2" do
      assert instructions(&workdir(&1, "/app")) == "WORKDIR /app"
    end

    test "arg/4" do
      for {add_instruction, expected} <- [
            {&arg(&1, "VERSION"), "ARG VERSION"},
            {&arg(&1, :MIX_ENV, "prod"), ~s(ARG MIX_ENV="prod")}
          ] do
        assert instructions(add_instruction) == expected
      end
    end

    test "stopsignal/2" do
      assert instructions(&stopsignal(&1, "SIGTERM")) == "STOPSIGNAL SIGTERM"
    end

    test "shell/2" do
      assert instructions(&shell(&1, ["/bin/bash", "-o", "pipefail", "-c"])) ==
               ~s(SHELL ["/bin/bash", "-o", "pipefail", "-c"])
    end

    test "healthcheck/3" do
      for {add_instruction, expected} <- [
            {&healthcheck(&1, "curl -f http://localhost/", interval: "30s", retries: 3),
             ~s(HEALTHCHECK --interval="30s" --retries=3 CMD curl -f http://localhost/)},
            {&healthcheck(&1, ["curl", "-f", "http://localhost/"]),
             ~s(HEALTHCHECK CMD ["curl", "-f", "http://localhost/"])},
            {&healthcheck(&1, nil), "HEALTHCHECK NONE"}
          ] do
        assert instructions(add_instruction) == expected
      end
    end
  end

  describe "sigil_h/2" do
    test "makes a here-document of a multi-line string" do
      script = ~h"""
        if [ "$ENV" = "prod" ]; then
          mix release
        fi
      """

      assert instructions(&run(&1, script)) ==
               """
               RUN <<EOT
                 if [ "$ENV" = "prod" ]; then
                   mix release
                 fi

               EOT\
               """
    end
  end

  describe "errors" do
    test "an instruction or a stage output without a stage raises" do
      message = "No stage defined. Use `stage/3` to start a stage first."

      assert_raise RuntimeError, message, fn -> pipeline("p") |> run("make") end
      assert_raise RuntimeError, message, fn -> pipeline("p") |> output("/app/doc") end
    end

    test "an unknown option raises" do
      assert_raise ArgumentError, fn -> pipeline("p") |> stage("app", unknown: true) end
    end
  end

  describe "Extra.assert_required_arg/2" do
    test "the RUN instruction fails when the arg is missing or empty, and passes when the arg is set" do
      instructions = instructions(&(&1 |> arg("DEPLOY_TARGET") |> assert_required_arg("DEPLOY_TARGET")))

      assert run_heredoc(instructions, [{"DEPLOY_TARGET", nil}]) == {"ERROR: 'DEPLOY_TARGET' is required\n", 1}
      assert run_heredoc(instructions, [{"DEPLOY_TARGET", ""}]) == {"ERROR: 'DEPLOY_TARGET' is required\n", 1}
      assert run_heredoc(instructions, [{"DEPLOY_TARGET", "aws"}]) == {"", 0}
    end
  end

  # dump/1 returns the Dockerfile without a final newline.
  defp dockerfile(expected), do: String.trim_trailing(expected, "\n")

  # The instructions that `add_instructions` appends to a stage, as dump/1 serializes them.
  defp instructions(add_instructions) do
    ["FROM scratch AS s" | instructions] =
      pipeline("p") |> stage("s") |> add_instructions.() |> dump() |> String.split("\n")

    Enum.join(instructions, "\n")
  end

  defp run_heredoc(instructions, env) do
    [_, script] = Regex.run(~r/<<EOT\n(.*)\nEOT/s, instructions)
    System.cmd("sh", ["-c", script], env: env, stderr_to_stdout: true)
  end
end
