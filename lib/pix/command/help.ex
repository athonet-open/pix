defmodule Pix.Command.Help do
  @moduledoc false

  defp _cmd(s), do: IO.ANSI.format([:green, s])
  defp _opt(s), do: IO.ANSI.format([:faint, :green, s])
  defp _var(s), do: IO.ANSI.format([:blue, s])
  defp _section(s), do: IO.ANSI.format([:bright, s])

  @spec cmd(OptionParser.argv()) :: :ok
  def cmd(argv) do
    argv =
      if argv == [] do
        ["ls", "graph", "run", "spec", "shell", "setup", "upgrade", "cache", "completion_script", "version", "help"]
      else
        argv
      end

    commands = Enum.map_join(argv, "\n", &help_cmd/1)

    Pix.Report.info("""
    Pix - Pipelines for buildx.

    #{_section("COMMANDS")}:

    #{commands}

    #{_section("ENVIRONMENT VARIABLES")}:

      These environment variables can be used to force/override some "internal" behaviour of pix.

      #{_var("PIX_DEBUG")}:                    Set to "true" to diplay debug logs
      #{_var("PIX_FORCE_PLATFORM_ARCH")}:      Set to "amd64"/"arm64" if you want to run the pipeline (and build docker images) with a non-native architecture
      #{_var("PIX_DOCKER_RUN_OPTS")}:          Set extra options for the `docker run` command
      #{_var("PIX_DOCKER_BUILD_OPTS")}:        Set extra options for the `docker buildx build` command
      #{_var("PIX_DOCKER_BUILDKIT_VERSION")}:  Use a specific version of docker buildkit.
                                    If specified, pix will start and use a buildkit docker instance with the specified version.
                                    Otherwise, pix will use the current selected builder instance (ref: docker buildx ls, docker buildx use)
      #{_var("PIX_DOCKER_BUILDX_DEBUG")}:      Set to "true" to enable `docker buildx debug`.
                                    If enabled and an error occurs in a `RUN` command, an interactive shell is presented
                                    which can be used for investigating the error interactively.
      #{_var("PIX_HOST_OS")}:                  Override the detected host OS (e.g. "Darwin", "Linux").
                                    Useful when running pix inside a container via the wrapper script.
      #{_var("PIX_HOST_USERID")}:              Override the detected host user ID (`id -u`).
      #{_var("PIX_HOST_GROUPID")}:             Override the detected host group ID (`id -g`).
                                    The wrapper script sets both, as pix runs as root in its container.
    """)

    :ok
  end

  defp help_cmd("ls") do
    """
    #{_cmd("pix ls")} [#{_opt("--verbose")}] [#{_opt("--hidden")}] [#{_opt("--format FORMAT")}] [PIPELINE]

      List the current project's pipelines.

      ARGS:
          PIPELINE            The selected pipeline (default: all the pipelines)

      FLAGS:
          #{_opt("--verbose")}           Show pipeline configuration details
          #{_opt("--hidden")}            Show also private stages

      OPTIONS:
          #{_opt("--format")}            Output format - "text", "json" (default "text").
                              "json" always has the details and every stage, private ones included.
    """
  end

  defp help_cmd("graph") do
    """
    #{_cmd("pix graph")} [#{_opt("--format FORMAT")}] PIPELINE

      Prints the pipeline graph.

        ARGS:
            PIPELINE            The selected pipeline

        OPTIONS:
            #{_opt("--format")}            Output format - "pretty", "dot" (default "pretty").
                                "dot" produces a DOT graph description of the pipeline graph in graph.dot in the current directory (dot -Tpng graph.dot -o graph.png).
    """
  end

  defp help_cmd("run") do
    """
    #{_cmd("pix run")} [#{_opt("--output")}] [#{_opt("--ssh SPEC")} ...] [#{_opt("--arg ARG")} ...] [#{_opt("--progress PROGRESS")}] [#{_opt("--target TARGET")} [#{_opt("--tag TAG")} [#{_opt("--save PATH")}]]] [#{_opt("--no-cache")}] [#{_opt("--no-cache-filter TARGET")} ...] PIPELINE

      Run PIPELINE.

      ARGS:
          PIPELINE            The selected pipeline

      FLAGS:
          #{_opt("--no-cache")}          Do not use cache when building the image
          #{_opt("--output")}            Output the target artifacts under #{Pix.Pipeline.output_dir()} directory

      OPTIONS:
          #{_opt("--arg")}*              Set one or more pipeline ARG (format KEY=value)
          #{_opt("--no-cache-filter")}*  Do not cache specified targets
          #{_opt("--progress")}          Set type of progress output - "auto", "plain", "tty", "rawjson" (default "auto")
          #{_opt("--save")}              Save the TARGET's docker image to PATH using `buildx --output type=docker`.
                              Automatically compresses with gzip if PATH ends with .gz.
                              Requires --target and --tag.
          #{_opt("--secret")}*           Forward one or more secrets to `buildx build`
          #{_opt("--ssh")}*              Forward SSH agent/keys to `buildx build` (format: default|<id>[=<socket>|<key>[,<key>]]).
                              Can be specified multiple times.
          #{_opt("--tag")}               Tag the TARGET's docker image (default: no tag)
                              Requires --target.
          #{_opt("--target")}            Run PIPELINE for a specific TARGET (default: the PIPELINE default targets, required if there are none)
    """
  end

  defp help_cmd("spec") do
    """
    #{_cmd("pix spec")} [#{_opt("--arg ARG")} ...] [#{_opt("--target TARGET")}] PIPELINE [PIPELINE ...]

      Print the run spec of each PIPELINE: what `pix run PIPELINE` gives to buildx.
      The run spec is a JSON object with the fields:
        pipeline       the name of the PIPELINE
        dockerfile     the Dockerfile, with the private stage "<DEFINITION_NAME>.pipeline" that collects the outputs of the run targets
                       (DEFINITION_NAME is the name that the pipeline definition gives itself)
        build_args     the build args that the Dockerfile declares, with their values
        platform       the platform of the build, from the host or PIX_FORCE_PLATFORM_ARCH
        dockerignore   the dockerignore patterns of the pipeline definition
        source         the pipeline source as .pix.exs configures it, with the commit of a git source

      The command prints one object per PIPELINE, in the order of the arguments.
      It prints the run specs only when all of them succeed. The command does not run the build.
      It ignores the user settings of the `run` command. The command writes the run specs to stdout
      and all the other messages to stderr.

      Print the Dockerfile of a pipeline with `pix spec PIPELINE | jq -r .dockerfile`.

      ARGS:
          PIPELINE            The selected pipelines

      OPTIONS:
          #{_opt("--arg")}*              Set one or more pipeline ARG (format KEY=value) for every PIPELINE
          #{_opt("--target")}            The run spec for a specific TARGET (default: the PIPELINE default targets, required if there are none).
                              Only with one PIPELINE.
    """
  end

  defp help_cmd("shell") do
    """
    #{_cmd("pix shell")} [#{_opt("--ssh SPEC")} ...] [#{_opt("--arg ARG")} ...] [#{_opt("--target TARGET")}] [#{_opt("--host")}] PIPELINE [COMMAND]

      Shell into the specified target of the PIPELINE.

      ARGS:
          PIPELINE            The selected pipeline
          COMMAND             If specified the COMMAND will be execute as a one-off command in the shell

      FLAGS:
          #{_opt("--host")}              The shell bind mounts the current working dir (reflect files changes between the host and the shell container)

      OPTIONS:
          #{_opt("--arg")}*              Set one or more pipeline ARG (format KEY=value)
          #{_opt("--secret")}*           Forward one or more secrets to `buildx build`
          #{_opt("--ssh")}*              Forward SSH agent/keys to the build and shell container (format: default|<id>[=<socket>|<key>[,<key>]]).
                              Custom key files are mounted read-only into the shell container.
                              Can be specified multiple times.
          #{_opt("--target")}            The shell target
    """
  end

  defp help_cmd("setup") do
    """
    #{_cmd("pix setup")}

      Run the interactive setup wizard to configure pix user settings.

      Guides you through setting default options for the run and shell commands,
      including SSH forwarding, output artifacts, and progress display preferences.

      Settings are saved to ~/.config/pix/settings.exs.
      The wizard runs automatically on first use if no settings file is found.
    """
  end

  defp help_cmd("upgrade") do
    """
    #{_cmd("pix upgrade [#{_opt("--dry-run")}]")}

      Upgrade pix to the latest version.

      FLAGS:
          #{_opt("--dry-run")}           Only check if an upgrade is available
    """
  end

  defp help_cmd("cache") do
    """
    #{_cmd("pix cache")} #{_opt("info")}|#{_opt("update")}|#{_opt("outdated")}|#{_opt("clear")}

      Cache management.

      ARGS:
          #{_opt("info")}                Show info about the cache
          #{_opt("update")}              Update the cache of remote git pipelines
          #{_opt("outdated")}            Check if cached pipelines are outdated
          #{_opt("clear")}               Clear the cache of remote git pipelines
    """
  end

  defp help_cmd("completion_script") do
    """
    #{_cmd("pix completion_script")} #{_opt("fish")}

      Display completion script.

      ARGS:
          SHELL_TYPE          The shell type - (supported: "fish")

      INSTALL:
          #{_cmd("pix completion_script fish")} > ~/.config/fish/completions/pix.fish
    """
  end

  defp help_cmd("version") do
    """
    #{_cmd("pix version")}

      Print the pix version.
    """
  end

  defp help_cmd("help") do
    """
    #{_cmd("pix help")} [COMMAND ...]

      Display help.

      ARGS:
          COMMAND             The command for which you want to display the help
    """
  end

  defp help_cmd(_), do: ""
end
