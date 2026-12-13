# 0002. The run spec for a cache of passed runs

Status: accepted

## Context

A project can skip a pipeline whose run already passed for the same content. To do so, it
computes a fingerprint of everything that changes the result of the run: the paths of the project
that the build reads, and what pix gives to BuildKit. The run spec of a pipeline is that second
part, and `pix spec` prints it.

Before this decision the run spec was the Dockerfile, the build args and the platform. Two more
things change what BuildKit sees, and the run spec did not have them:

- the dockerignore of the pipeline definition, which restricts the main build context;
- the pipeline source, from which the build copies files with `from: pipeline_ctx()`. For a git
  source, the URI and the ref do not identify the content: pix clones a ref once and reuses the
  checkout, so the same URI and ref can give different content on two hosts, or after the ref
  moves.

`pix spec` took one pipeline per call. A call costs a few seconds, almost all of it the start of
pix and the load of the project; a project with hundreds of pipelines needs one call for all of
them. `Pix.Project.run_spec/1` let a pipeline definition read the run specs of the other pipelines
inside `pipeline_spec/1`, the pattern of a pipeline that builds nothing.

A pipeline definition can already restrict its main build context to the paths that its build
reads: it writes its `dockerignore:` as an allow-list (`**`, then `!<path>` for each path), and
BuildKit enforces it. A read outside the allow-list fails.

## Decision

1. The run spec has two more fields:
   - `dockerignore`: the patterns of the pipeline definition, as pix writes them; `[]` when the
     definition gives none.
   - `source`: the `from:` map of `.pix.exs`, with the same keys, as written. pix does not
     normalize a local path: `./x` and `x` are two sources. A git source also has `commit`, the
     `HEAD` of the checkout that the build uses.
2. `pix spec` takes one or more pipelines, loads the project once, and prints one JSON object per
   pipeline, in the order of the arguments, each with a `pipeline` field. A pipeline given twice
   is printed twice. pix adds no hash: a consumer hashes the object itself.
3. `pix spec` prints all the run specs or, on an error, none. The error names the pipeline that
   failed.
4. `pix spec` accepts only `--arg` and `--target`, the options that change the run spec. `--arg`
   applies to every pipeline; `--target` needs exactly one pipeline. It ignores the `run` options
   of the user settings, so the run spec does not depend on the host that prints it.
5. The platform is the host or `PIX_FORCE_PLATFORM_ARCH`, once per call. A consumer that needs two
   platforms calls `pix spec` twice.
6. The paths that a build reads are the allow-list of its dockerignore, which the author of the
   pipeline definition writes. pix derives nothing from the Dockerfile.

## Breaking changes

- `pix spec` prints JSON only: the `--format` option and the Dockerfile format are removed.
  `pix spec PIPELINE | jq -r .dockerfile` prints the Dockerfile.
- `pix spec` fails with the options of `pix run` other than `--arg` and `--target`, and no longer
  applies the `run` options of the user settings.
- `Pix.Project.run_spec/1` is removed, with no deprecation.

## Alternatives that do not work

- pix derives the read paths from the calls of the SDK (`copy`, `add`, bind mounts). pix would
  have to copy the rules of the Dockerfile frontend of BuildKit: the scope and expansion of `ARG`
  and `ENV` (an `ENV` can come from the config of a base image), the modifiers of a variable, the
  stages that the targets reach, what `from:` names (a stage, a named context, an image), the
  mount specs written as strings, symlinks, and the version of the frontend. An unset variable
  expands to empty without error, so a mistake gives a set of paths that is too small, the failure
  that matters. A definition can also bypass the SDK calls with `append_instruction/4`.
- pix reads the read paths from BuildKit. The Dockerfile frontend computes them when it converts
  the Dockerfile to LLB. Reading them needs that conversion, in Go, and the image configs from the
  registry: too much machinery for one use.
- One `pix spec` call per pipeline: the start of pix and the load of the project dominate, and
  repeat for each pipeline.

## Consequences

- A consumer computes the fingerprint of a pipeline from `pix ls` and `pix spec` alone, without a
  pipeline of its own.
- A missing path in an allow-list breaks the build, instead of leaving a fingerprint that misses
  an input.
- The allow-list does not check a copy with a glob: a glob whose matches are all outside it can
  copy nothing and succeed. The files that a glob copies must be inside the allow-list.
- The dockerignore applies to the whole Dockerfile, so the allow-list covers the stages of every
  target, not only the default ones.
- The full run spec, Dockerfile included, is in the output: a person can diff two run specs to see
  why a fingerprint changed.
