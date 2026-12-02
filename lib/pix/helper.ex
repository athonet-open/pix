defmodule Pix.Helper do
  @moduledoc false

  @spec uuid :: String.t()
  def uuid do
    Base.encode32(:crypto.strong_rand_bytes(16), case: :lower, padding: false)
  end

  @spec compile_file(Path.t()) :: module()
  def compile_file(path) do
    res =
      try do
        Code.compiler_options(ignore_module_conflict: true)
        res = Code.compile_file(path)
        Code.compiler_options(ignore_module_conflict: false)
        res
      rescue
        e in Pix.Error ->
          reraise e, __STACKTRACE__

        e ->
          reraise Pix.Error, [message: Exception.message(e) <> "\n"], __STACKTRACE__
      end

    case res do
      # accept exactly one module per file
      [{module, _}] ->
        module

      _ ->
        raise Pix.Error, "Expected #{path} to define exactly one module per file\n"
    end
  end

  @spec eval_file(Path.t()) :: term()
  def eval_file(path) do
    Code.compiler_options(ignore_module_conflict: true)
    res = Code.eval_file(path)
    Code.compiler_options(ignore_module_conflict: false)
    res
  rescue
    e in Pix.Error ->
      reraise e, __STACKTRACE__

    e ->
      reraise Pix.Error, [message: Exception.message(e) <> "\n"], __STACKTRACE__
  end

  @spec option_parser_parse!(OptionParser.argv(), OptionParser.options()) ::
          {OptionParser.parsed(), args :: [String.t()]}
  def option_parser_parse!(argv, opts) do
    case OptionParser.parse(argv, opts) do
      {cli_opts, args, []} ->
        {cli_opts, args}

      {_, _, invalid} ->
        msgs = Enum.map_join(invalid, "\n", fn {opt, _} -> "  invalid option: #{opt}" end)
        raise Pix.Error, "#{msgs}\n"
    end
  end
end
