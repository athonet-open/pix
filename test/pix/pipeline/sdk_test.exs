defmodule Pix.Pipeline.SDKTest do
  use ExUnit.Case, async: true

  import Pix.Pipeline.SDK
  import Pix.Pipeline.SDK.Extra

  describe "dump/1" do
    test "a multistage pipeline definition" do
      pipeline =
        pipeline("gohello")
        |> stage("build", from: "golang:1.23", private: true)
        |> copy("hello.go", ".")
        |> run("go build -o hello hello.go")
        |> stage("app", from: "scratch")
        |> copy("hello", ".", from: "build")
        |> cmd(["/hello"])

      assert dump(pipeline) ==
               dockerfile("""
               FROM golang:1.23 AS build
               COPY hello.go .
               RUN go build -o hello hello.go

               FROM scratch AS app
               COPY --from="build" hello .
               CMD ["/hello"]
               """)
    end

    test "parser directives and global args come before the stages" do
      pipeline =
        pipeline("p", directives: ["syntax=docker/dockerfile:1.4", "escape=\\"])
        |> global_arg("BASE_IMAGE", "alpine:3.20")
        |> global_arg(:VERSION)
        |> stage("app", from: "${BASE_IMAGE}")

      assert dump(pipeline) ==
               dockerfile("""
               # syntax=docker/dockerfile:1.4
               # escape=\\
               ARG BASE_IMAGE="alpine:3.20"
               ARG VERSION
               FROM ${BASE_IMAGE} AS app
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

  describe "stage/3" do
    test "starts a FROM instruction with the stage name" do
      assert pipeline("p") |> stage("build", from: "golang:1.23") |> dump() ==
               dockerfile("""
               FROM golang:1.23 AS build
               """)
    end

    test "the base image is scratch by default" do
      assert pipeline("p") |> stage("app") |> dump() ==
               dockerfile("""
               FROM scratch AS app
               """)
    end
  end

  describe "instructions" do
    test "run/3 in shell form" do
      assert instructions(&run(&1, "make all")) == "RUN make all"
    end

    test "run/3 in exec form" do
      assert instructions(&run(&1, ["make", "all"])) == ~s(RUN ["make", "all"])
    end

    test "run/3 with options" do
      assert instructions(&run(&1, "make", mount: "type=cache,target=/root/.cache", network: "none")) ==
               ~s(RUN --mount="type=cache,target=/root/.cache" --network="none" make)
    end

    test "cmd/2 in shell form" do
      assert instructions(&cmd(&1, "nginx -g 'daemon off;'")) == "CMD nginx -g 'daemon off;'"
    end

    test "cmd/2 in exec form" do
      assert instructions(&cmd(&1, ["nginx", "-g", "daemon off;"])) == ~s(CMD ["nginx", "-g", "daemon off;"])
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

    test "add/4 with one source" do
      assert instructions(&add(&1, "https://example.com/app.tar.gz", "/opt/")) ==
               "ADD https://example.com/app.tar.gz /opt/"
    end

    test "add/4 with many sources and options" do
      assert instructions(&add(&1, ["a.txt", "b.txt"], "/opt/", chmod: "644", chown: "app:app")) ==
               ~s(ADD --chmod="644" --chown="app:app" a.txt b.txt /opt/)
    end

    test "copy/4 with one source" do
      assert instructions(&copy(&1, "mix.exs", ".")) == "COPY mix.exs ."
    end

    test "copy/4 with many sources and options" do
      assert instructions(&copy(&1, ["/build/a", "/build/b"], "/app/", from: "build", chmod: "755", chown: "app")) ==
               ~s(COPY --from="build" --chmod="755" --chown="app" /build/a /build/b /app/)
    end

    test "copy/4 from the pipeline context" do
      assert instructions(&copy(&1, "setup.sh", "/opt/", from: pipeline_ctx())) ==
               ~s(COPY --from="pipeline_ctx" setup.sh /opt/)
    end

    test "entrypoint/2 in shell form" do
      assert instructions(&entrypoint(&1, "/app/start.sh")) == "ENTRYPOINT /app/start.sh"
    end

    test "entrypoint/2 in exec form" do
      assert instructions(&entrypoint(&1, ["/app/start", "--port", "80"])) ==
               ~s(ENTRYPOINT ["/app/start", "--port", "80"])
    end

    test "entrypoint/2 with an empty exec form" do
      assert instructions(&entrypoint(&1, [])) == "ENTRYPOINT []"
    end

    test "volume/2 with one volume" do
      assert instructions(&volume(&1, "/data")) == "VOLUME /data"
    end

    test "volume/2 with many volumes" do
      assert instructions(&volume(&1, ["/data", "/logs"])) == ~s(VOLUME ["/data", "/logs"])
    end

    test "user/2" do
      assert instructions(&user(&1, "app:app")) == "USER app:app"
    end

    test "workdir/2" do
      assert instructions(&workdir(&1, "/app")) == "WORKDIR /app"
    end

    test "arg/4 without a default value" do
      assert instructions(&arg(&1, "VERSION")) == "ARG VERSION"
    end

    test "arg/4 with a default value" do
      assert instructions(&arg(&1, :MIX_ENV, "prod")) == ~s(ARG MIX_ENV="prod")
    end

    test "stopsignal/2" do
      assert instructions(&stopsignal(&1, "SIGTERM")) == "STOPSIGNAL SIGTERM"
    end

    test "shell/2" do
      assert instructions(&shell(&1, ["/bin/bash", "-o", "pipefail", "-c"])) ==
               ~s(SHELL ["/bin/bash", "-o", "pipefail", "-c"])
    end

    test "healthcheck/3 in shell form with options" do
      assert instructions(&healthcheck(&1, "curl -f http://localhost/", interval: "30s", retries: 3)) ==
               ~s(HEALTHCHECK --interval="30s" --retries=3 CMD curl -f http://localhost/)
    end

    test "healthcheck/3 in exec form" do
      assert instructions(&healthcheck(&1, ["curl", "-f", "http://localhost/"])) ==
               ~s(HEALTHCHECK CMD ["curl", "-f", "http://localhost/"])
    end

    test "healthcheck/3 without a command disables the health check" do
      assert instructions(&healthcheck(&1, nil)) == "HEALTHCHECK NONE"
    end

    test "output/2 adds no instruction" do
      assert instructions(&(&1 |> output("/app/doc") |> output(["/app/a", "/app/b"]))) == ""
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

    test "makes a here-document of a single-line string" do
      assert ~h"echo hello" == "<<EOT\necho hello\nEOT"
    end
  end

  describe "metadata" do
    test "pipeline definition options" do
      pipeline =
        pipeline("p",
          description: "My pipeline",
          dockerignore: [".git", "_build"],
          directives: ["syntax=docker/dockerfile:1.4"]
        )

      assert %{
               name: "p",
               description: "My pipeline",
               dockerignore: [".git", "_build"],
               directives: ["syntax=docker/dockerfile:1.4"]
             } = pipeline
    end

    test "pipeline definition defaults" do
      assert %{description: "", dockerignore: [], directives: []} = pipeline("p")
    end

    test "stage options" do
      pipeline =
        pipeline("p")
        |> stage("base", private: true, cache: false, description: "The base stage")
        |> stage("app")

      assert %{private: true, cache: false, description: "The base stage"} = stage!(pipeline, "base")
      assert %{private: false, cache: true, description: nil} = stage!(pipeline, "app")
    end

    test "stage outputs" do
      pipeline =
        pipeline("p")
        |> stage("docs")
        |> output("/app/doc")
        |> output(["/app/a", "/app/b"])
        |> stage("app")

      assert stage!(pipeline, "docs").outputs == ["/app/doc", "/app/a", "/app/b"]
      assert stage!(pipeline, "app").outputs == []
    end

    test "global args and stage args with default values and descriptions" do
      pipeline =
        pipeline("p")
        |> global_arg("BASE_IMAGE", "alpine:3.20", description: "The base image")
        |> global_arg(:VERSION)
        |> stage("build")
        |> arg("MIX_ENV", "prod", description: "The Mix environment")
        |> arg(:TOKEN)
        |> stage("app")

      assert pipeline.args_ == %{
               "BASE_IMAGE" => %{default: "alpine:3.20", description: "The base image"},
               VERSION: %{default: nil, description: nil}
             }

      assert stage!(pipeline, "build").args_ == %{
               "MIX_ENV" => %{default: "prod", description: "The Mix environment"},
               TOKEN: %{default: nil, description: nil}
             }

      assert stage!(pipeline, "app").args_ == %{}
    end
  end

  describe "errors" do
    test "an instruction without a stage raises" do
      assert_raise RuntimeError, "No stage defined. Use `stage/3` to start a stage first.", fn ->
        pipeline("p") |> run("make")
      end
    end

    test "a stage arg without a stage raises" do
      assert_raise RuntimeError, "No stage defined. Use `stage/3` to start a stage first.", fn ->
        pipeline("p") |> arg("VERSION")
      end
    end

    test "a stage output without a stage raises" do
      assert_raise RuntimeError, "No stage defined. Use `stage/3` to start a stage first.", fn ->
        pipeline("p") |> output("/app/doc")
      end
    end

    test "an unknown option raises" do
      assert_raise ArgumentError, fn -> pipeline("p", unknown: true) end
      assert_raise ArgumentError, fn -> pipeline("p") |> stage("app", unknown: true) end
      assert_raise ArgumentError, fn -> pipeline("p") |> global_arg("A", nil, unknown: true) end
      assert_raise ArgumentError, fn -> pipeline("p") |> stage("app") |> arg("A", nil, unknown: true) end
    end
  end

  describe "Extra.assert_required_arg/2" do
    setup do
      %{instructions: instructions(&(&1 |> arg("DEPLOY_TARGET") |> assert_required_arg("DEPLOY_TARGET")))}
    end

    test "adds a RUN instruction that tests the arg", %{instructions: instructions} do
      assert instructions ==
               """
               ARG DEPLOY_TARGET
               RUN <<EOT
                 test -n "${DEPLOY_TARGET}" || (echo "ERROR: 'DEPLOY_TARGET' is required" && exit 1)

               EOT\
               """
    end

    test "the RUN instruction fails when the arg is missing or empty", %{instructions: instructions} do
      assert run_heredoc(instructions, [{"DEPLOY_TARGET", nil}]) == {"ERROR: 'DEPLOY_TARGET' is required\n", 1}
      assert run_heredoc(instructions, [{"DEPLOY_TARGET", ""}]) == {"ERROR: 'DEPLOY_TARGET' is required\n", 1}
    end

    test "the RUN instruction passes when the arg is set", %{instructions: instructions} do
      assert run_heredoc(instructions, [{"DEPLOY_TARGET", "aws"}]) == {"", 0}
    end
  end

  # dump/1 returns the Dockerfile without a final newline.
  defp dockerfile(expected), do: String.trim_trailing(expected, "\n")

  # The instructions that `add_instructions` appends to a stage, as dump/1 serializes them.
  defp instructions(add_instructions) do
    "FROM scratch AS s\n" <> instructions = dump(pipeline("p") |> stage("s") |> add_instructions.()) <> "\n"

    String.trim_trailing(instructions, "\n")
  end

  defp stage!(pipeline, name), do: Enum.find(pipeline.stages, &(&1.stage == name)) || flunk("no stage #{name}")

  defp run_heredoc(instructions, env) do
    [_, script] = Regex.run(~r/<<EOT\n(.*)\nEOT/s, instructions)
    System.cmd("sh", ["-c", script], env: env, stderr_to_stdout: true)
  end
end
