defmodule Pix.Command.HelpTest do
  use Pix.CommandCase

  test "help prints the help of all the commands" do
    assert {:ok, stdout, _stderr} = pix(["help"])

    assert stdout =~ "\npix ls"
    assert stdout =~ "\npix graph"
    assert stdout =~ "ENVIRONMENT VARIABLES:"
  end

  test "help COMMAND prints the help of COMMAND only" do
    assert {:ok, stdout, _stderr} = pix(["help", "graph"])

    assert stdout =~ "\npix graph [--format FORMAT] PIPELINE\n\n  Prints the pipeline graph.\n"
    refute stdout =~ "\npix ls"
  end

  test "help with an unknown command prints no command help" do
    assert {:ok, stdout, _stderr} = pix(["help", "unknown"])

    assert stdout =~ "COMMANDS:"
    refute stdout =~ "\npix "
  end
end
