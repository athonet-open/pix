defmodule Pix.Error do
  @moduledoc false

  # Stops the current pix command. `Pix.main/1` reports `message` (if not nil) and exits with `exit_status`.
  # `message` is nil when the failure output is already printed (e.g. by docker).
  defexception message: nil, exit_status: 1

  @type t :: %__MODULE__{message: String.t() | nil, exit_status: pos_integer()}
end
