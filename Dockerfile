ARG ELIXIR_VERSION=1.20.4-erlang-29.0.6-debian-trixie-20261027-slim
ARG DOCKER_VERSION=29.10.1
ARG BUILDX_VERSION=0.39.1

# The image is based on Debian (glibc): GitHub Actions runs JavaScript actions in an Alpine (musl)
# job container on x64 runners only, and the image is the job container of CI jobs on arm64 too.

FROM docker.io/library/docker:${DOCKER_VERSION}-cli AS docker_cli
FROM docker.io/docker/buildx-bin:${BUILDX_VERSION} AS buildx


FROM docker.io/hexpm/elixir:${ELIXIR_VERSION} AS bootstrap
ARG VERSION
ENV VERSION=${VERSION}
# ERL_FLAGS="+JPperf true" is a workaround to "fix" the problem of docker cross-platform builds via QEMU.
# REF:  https://elixirforum.com/t/mix-deps-get-memory-explosion-when-doing-cross-platform-docker-build/57157
ENV ERL_FLAGS="+JPperf true"
ENV MIX_ENV=prod
WORKDIR /code
RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential ca-certificates curl git \
    && rm -rf /var/lib/apt/lists/*
COPY mix.exs ./
COPY mix.lock ./
COPY config ./config
COPY lib ./lib
COPY shell_completions ./shell_completions
RUN mix deps.get
RUN mix compile --warnings-as-errors
RUN mix escript.build


FROM docker.io/hexpm/elixir:${ELIXIR_VERSION} AS pix
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl git openssh-client \
    && rm -rf /var/lib/apt/lists/*
COPY --from=docker_cli /usr/local/bin/docker /usr/local/bin/docker
COPY --from=buildx /buildx /usr/local/libexec/docker/cli-plugins/docker-buildx
RUN git config --global --add safe.directory "*"
COPY --from=bootstrap /code/pix /usr/local/bin/pix
ENTRYPOINT ["/usr/local/bin/pix"]
