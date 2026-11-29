# Pix

Pix runs pipelines: Docker multistage builds that are defined in Elixir and executed with `docker buildx build`.

## Language

### Project

**Project**:
A repository that declares its pipeline aliases in a `.pix.exs` file.

**Pipeline alias**:
A named configuration in `.pix.exs` that selects a pipeline source and sets its default args and default targets. The `pix` commands take a pipeline alias as their argument. Many pipeline aliases can use the same pipeline.
_Avoid_: pipeline (for this concept), pipeline entry, pipeline name

**Pipeline source**:
The location of a pipeline: a local path or a git repository at a ref, with an optional sub-directory that contains `pipeline.exs`.
_Avoid_: from

**Default args**:
The build arguments that a pipeline alias gives to its pipeline.

**Default targets**:
The targets that `pix run` runs for a pipeline alias when the user gives no target. A pipeline alias can have no default targets.

### Pipeline

**Pipeline**:
The definition of a Docker multistage build in a `pipeline.exs` file, written with `Pix.Pipeline.SDK`.
_Avoid_: pipeline definition (when "pipeline" is sufficient), pipeline alias

**Pipeline name**:
The name that a pipeline gives itself as the first argument of `pipeline/2`. Pix uses it to name the stages and images that Pix generates. It is not a prefix of the author's stage names.
_Avoid_: name, pipeline alias

**Stage**:
A named Docker build stage of a pipeline.

**Target**:
A stage that is not private. A user can select a target with `--target`.

**Private stage**:
A stage that only other stages can use. A user cannot select it as a target.

**Pipeline context**:
The root directory of the pipeline source: the local path or the git checkout, without the sub-directory. A pipeline copies its own files from the pipeline context with `pipeline_ctx()`.
_Avoid_: pipeline directory, the directory that contains `pipeline.exs`
