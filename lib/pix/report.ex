defmodule Pix.Report do
  @moduledoc false

  @pers_term {__MODULE__, :enabled}
  @device_pers_term {__MODULE__, :device}

  @spec enable :: :ok
  def enable, do: :persistent_term.put(@pers_term, true)

  @spec disable :: :ok
  def disable, do: :persistent_term.put(@pers_term, false)

  @spec use_stderr :: :ok
  def use_stderr, do: :persistent_term.put(@device_pers_term, :stderr)

  @spec enabled? :: boolean()
  defp enabled?, do: :persistent_term.get(@pers_term, true)

  @spec write(IO.chardata()) :: :ok
  defp write(msg), do: IO.write(:persistent_term.get(@device_pers_term, :stdio), msg)

  @spec info(IO.chardata()) :: :ok
  def info(msg) do
    if enabled?() do
      write(msg)
    end
  end

  @spec error(IO.chardata()) :: :ok
  def error(msg) do
    if enabled?() do
      write(IO.ANSI.format([:red, msg]))
    end
  end

  @spec internal(IO.chardata()) :: :ok
  def internal(msg) do
    if enabled?() do
      write(IO.ANSI.format([:faint, msg]))
    end
  end

  @spec debug(IO.chardata()) :: :ok
  def debug(msg) do
    if System.get_env("PIX_DEBUG") == "true" and enabled?() do
      write(IO.ANSI.format([:faint, msg]))
    end
  end
end
