defmodule Pix.Command.GraphTest do
  use Pix.CommandCase

  @moduletag fixture: "graph"

  test "prints the stage graph of the pipeline definition" do
    assert {:ok, stdout, _stderr} = pix(["graph", "diamond"])

    assert stdout =~ """
           Pipeline graph:

           diamond
           └─ docker.io/library/alpine:3
              └─ graph.base
                 ├─ graph.lint
                 │  └─ graph.test
                 └─ graph.build
                    └─ graph.test
           """

    assert {:ok, ^stdout, _stderr} = pix(["graph", "diamond", "--format", "pretty"])
  end

  test "--format dot writes the stage graph to graph.dot" do
    # A fake `dot` makes the result independent of the `dot` command on the host
    bin_dir = Path.join(System.fetch_env!("TMPDIR"), "bin")
    File.mkdir_p!(bin_dir)
    File.write!(Path.join(bin_dir, "dot"), "#!/bin/sh\n")
    File.chmod!(Path.join(bin_dir, "dot"), 0o755)
    System.put_env("PATH", "#{bin_dir}:#{System.get_env("PATH")}")

    assert {:ok, stdout, _stderr} = pix(["graph", "diamond", "--format", "dot"])

    assert stdout =~ "Generated graph.dot\n"
    assert ["strict digraph {" | statements] = String.split(File.read!("graph.dot"), "\n", trim: true)
    assert ~s("graph.test") in statements
    assert ~s("graph.base" -> "graph.lint") in statements
  end

  test "fails without a pipeline" do
    assert_one_pipeline_required("graph")
  end
end
