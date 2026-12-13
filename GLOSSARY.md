# Pix

Pix runs pipelines: Docker multistage builds that are defined in Elixir and executed with `docker buildx build`.

## Language

### Project

**Project**:
A repository that declares its pipelines in a `.pix.exs` file.

**Pipeline**:
A named entry in `.pix.exs` that selects a pipeline source and sets its default args and default targets. The `pix` commands take a pipeline as their argument. Many pipelines can use the same pipeline definition.
_Avoid_: pipeline alias, pipeline entry

**Pipeline name**:
The key of a pipeline in `.pix.exs`. It identifies the pipeline within the project.
_Avoid_: alias

**Pipeline source**:
The location of a pipeline definition: a local path or a git repository at a ref, with an optional sub-directory that contains `pipeline.exs`.
_Avoid_: from

**Default args**:
The build arguments that a pipeline gives to its pipeline definition.

**Default targets**:
The targets that `pix run` runs for a pipeline when the user gives no target. A pipeline can have no default targets.

### Pipeline definition

**Pipeline definition**:
The Docker multistage build in a `pipeline.exs` file, written with `Pix.Pipeline.SDK`.
_Avoid_: pipeline (for this concept)

**Definition name**:
The name that a pipeline definition gives itself as the first argument of `pipeline/2`. Pix uses it to name the stages and images that Pix generates. It is not a prefix of the author's stage names.
_Avoid_: pipeline name

**Stage**:
A named Docker build stage of a pipeline definition.

**Target**:
A stage that is not private. A user can select a target with `--target`.

**Private stage**:
A stage that only other stages can use. A user cannot select it as a target.

**Global arg**:
A build argument that a pipeline definition declares with `global_arg/4`. Pix writes it before the first stage of the Dockerfile. It can have a default value and a description.

**Stage arg**:
A build argument that a pipeline definition declares in a stage with `arg/4`. It can have a default value and a description.

**Pipeline context**:
The root directory of the pipeline source: the local path or the git checkout, without the sub-directory. A pipeline definition copies its own files from the pipeline context with `pipeline_ctx()`.
_Avoid_: pipeline directory, the directory that contains `pipeline.exs`

### Run

**Run spec**:
What `pix run` gives to BuildKit for a pipeline: the Dockerfile, the build args, the platform, the dockerignore and the pipeline source, with its commit for a git source. `pix spec` prints it as JSON.

**Docker access**:
The access of a `RUN` instruction to the Docker daemon of the host, which a pipeline definition gives with `docker: true` in `run/3`. The `RUN` gets the address of the Docker API in `DOCKER_HOST`, and the gateway of the `bridge` network, where it reaches the ports that its containers publish on the host, in `PIX_DOCKER_GATEWAY`, both as build secrets.
_Avoid_: Docker-in-Docker, service containers

**Docker access proxy**:
The container that `pix run` and `pix shell` start on the `bridge` network when they build a stage with Docker access. It forwards the Docker API to the Docker socket of the host, and lives as long as the builds.
