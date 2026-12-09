defmodule Pix.Command.GraphTest do
  use Pix.CommandCase

  @moduletag fixture: "graph"

  test "prints the stage graph of the pipeline definition" do
    assert {:ok, stdout, _stderr} = pix(["graph", "diamond"])

    assert stdout =~ """
           Pipeline graph:

           diamond
           ├─ docker.io/library/alpine:3
           │  └─ graph.base
           │     ├─ graph.lint
           │     │  └─ graph.test
           │     └─ graph.build
           │        └─ graph.test
           └─ docker.io/library/busybox:1
              └─ graph.build
                 └─ graph.test
           """

    assert {:ok, ^stdout, _stderr} = pix(["graph", "diamond", "--format", "pretty"])
  end

  test "--format dot writes the stage graph to graph.dot, and graph.png when dot is on PATH" do
    # A PATH with only the commands that pix needs, and later a fake `dot`
    bin_dir = Path.join(System.fetch_env!("TMPDIR"), "bin")
    File.mkdir_p!(bin_dir)
    for command <- ~w(docker git id uname), do: File.ln_s!(System.find_executable(command), Path.join(bin_dir, command))
    System.put_env("PATH", bin_dir)

    assert {:ok, stdout, _stderr} = pix(["graph", "diamond", "--format", "dot"])

    assert stdout =~ "Generated graph.dot\n'dot' command not found, cannot generate graph.png\n"
    assert ["strict digraph {" | statements] = String.split(File.read!("graph.dot"), "\n", trim: true)
    assert ~s("graph.test") in statements
    assert ~s("graph.base" -> "graph.lint") in statements

    File.write!(Path.join(bin_dir, "dot"), "#!/bin/sh\n")
    File.chmod!(Path.join(bin_dir, "dot"), 0o755)

    assert {:ok, stdout, _stderr} = pix(["graph", "diamond", "--format", "dot"])
    assert stdout =~ "Generated graph.dot\nGenerated graph.png\n"
  end

  @tag fixture: "docker_access"
  test "marks the stages with Docker access, and links the stages that a RUN mounts" do
    assert {:ok, stdout, _stderr} = pix(["graph", "svc"])

    assert stdout =~ """
           svc
           └─ docker.io/library/alpine:3
              ├─ svc.report
              ├─ svc.lint
              └─ svc.services (Docker access)
                 ├─ svc.report
                 └─ svc.test
           """

    assert {:ok, _stdout, _stderr} = pix(["graph", "svc", "--format", "dot"])
    assert ~S|"svc.services" [label="svc.services\n(Docker access)"]| in String.split(File.read!("graph.dot"), "\n")
  end

  test "fails without a pipeline" do
    assert_one_pipeline_required("graph")
  end
end
