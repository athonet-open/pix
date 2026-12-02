defmodule PixTest do
  use Pix.CommandCase

  @moduletag fixture: "project"

  test "fails for an unknown command" do
    assert {%Pix.Error{exit_status: 1, message: message}, _stdout, _stderr} = pix(["deploy", "app"])
    assert message == ~s(Unknown command ["deploy", "app"]\n)
  end

  test "fails for invalid command line options" do
    assert {%Pix.Error{exit_status: 1, message: message}, _stdout, _stderr} =
             pix(["run", "--unknown", "--verbose", "app"])

    assert message == "  invalid option: --unknown\n  invalid option: --verbose\n"
  end

  test "version prints the version" do
    assert {:ok, stdout, _stderr} = pix(["version"])
    assert stdout == "#{Application.fetch_env!(:pix, :version)}\n"
  end
end
