# 0001. Docker access for a `RUN` instruction

Status: accepted

## Context

Pix runs every step of a pipeline as a `RUN` instruction of a BuildKit build. A `RUN` has no access
to the Docker daemon. Some steps need it: for example, tests that start the services they test
against (an identity provider, a directory, a database) as containers, through the Docker API.

Pix stays generic: it does not know about services, test frameworks or languages. It gives the
step the Docker API, and the step manages its own containers.

## Decision

1. A pipeline definition gives Docker access to one `RUN` with `docker: true` in
   `Pix.Pipeline.SDK.run/3`. Only that `RUN` gets the address of the proxy.
2. When `pix run` builds a stage with Docker access (a selected target, or a stage it depends on),
   it starts the Docker access proxy before the build. `pix shell` does the same for the build of
   the shell image. The proxy is a `socat` container on the `bridge` network, which listens on
   TCP 2375 and forwards to the Docker socket of the host. Its image is pinned by digest in pix,
   because pix also runs as an escript on the host, without its own image. Without such a stage,
   pix starts nothing.
3. The `RUN` reaches the proxy by its IP on the `bridge` network. Pix passes the address as a
   build secret (`--secret id=pix_docker_access,env=…`), and the `RUN` mounts it as `DOCKER_HOST`
   (`--mount=type=secret,id=pix_docker_access,env=DOCKER_HOST`). A secret is not part of the cache
   key: a `RUN` with unchanged inputs comes from the cache, although the IP changes on every run.
   The `RUN` reaches a port that a container publishes on the host at the gateway of the `bridge`
   network, not at the proxy. Pix reads the gateway from the endpoint of the proxy on that network,
   and passes it the same way (`--secret id=pix_docker_gateway,env=…`), mounted as
   `PIX_DOCKER_GATEWAY`.
4. The proxy lives as long as the builds, and never longer than the pix process. After the builds,
   pix removes it with `docker rm --force`. Its shell also waits for the end of its stdin, which pix
   holds open: however pix ends (exit, error, Ctrl-C, kill), stdin closes, the proxy stops, and
   `docker run --rm` removes it.
5. The builder must reach the `bridge` network of the daemon that runs the proxy: the `docker`
   driver, or the `docker-container` driver on the same daemon. For any other driver (`remote`,
   `kubernetes`), pix fails before the build.
6. The `env=` form of a secret mount needs the Dockerfile frontend 1.10 or later. Pix writes no
   `syntax` directive: the BuildKit of the builder must have such a frontend built in.

## Alternatives that do not work

- A bind mount of the Docker socket into the `RUN`: the build context copies the socket as an
  empty regular file.
- `--ssh <id>=/var/run/docker.sock`: buildx relays only the ssh-agent protocol over that socket,
  and the Docker CLI gets `EOF`.
- The address as a build arg: a build arg is part of the cache key, and the IP changes on every
  run, so the `RUN` would never come from the cache.
- The gateway found by the `RUN` itself, from its default route: the route depends on how the
  builder networks a `RUN`, which pix does not set, while the `bridge` network is the one where
  pix starts the proxy.
- Removing the proxies that an earlier pix left by their age: a proxy younger than the threshold
  stays until a later run, and an older one can belong to a pix that still runs on the same host.
  Tying the proxy to the stdin of pix leaves nothing behind and touches no other run.

## Consequences

- A `RUN` with Docker access has the whole Docker API, which is root access to the host.
- The proxy has no authentication. The address is not an access control: while the proxy lives,
  every `RUN` of every build on the Docker daemon, the other stages of the pipeline included, and
  every container on the `bridge` network can reach it.
- A run without a stage with Docker access starts no proxy, so the exposure lasts only while a
  build needs it. Docker access fits pipelines whose builds and containers on the daemon are all
  trusted.
- The containers that a `RUN` starts are not part of the build. The `RUN` removes them; pix does
  not remove the containers of a `RUN` that the build stops.
- The container of `pix shell` already has the Docker socket of the host; Docker access does not
  change it. The proxy stops before the shell starts.
