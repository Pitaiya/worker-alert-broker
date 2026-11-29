defmodule WorkerAlertBroker.Scanner do
  @moduledoc """
  Runs a Ruby scanner gem (such as `gem-critic-alerts`) for one alert.

  The BEAM cannot load a gem, so the scanner runs as an operating system
  process. The broker writes one line of JSON to its stdin and reads one line of
  JSON from its stdout. One process serves one alert.

  The request is `%{"api_version" => 1, "alert" => ..., "service" => ...,
  "related" => ...}`. The response is `%{"api_version" => 1, "scanner" => id,
  "assessment" => map}`. The scanner only interprets the data it receives: it
  does no I/O and holds no business rules. The broker decides what to trigger.

  The shape of `alert`, `service`, `related` and `assessment` is still open and
  will live in `contracts`, so this module passes them through untouched.
  """

  @api_version 1
  @default_timeout 10_000
  @max_line 1_048_576

  @type command :: {executable :: String.t(), args :: [String.t()]}
  @type reason ::
          :executable_not_found
          | :timeout
          | :response_too_long
          | :input_closed
          | {:crashed, term()}
          | {:exit_status, non_neg_integer()}
          | {:invalid_response, term()}
          | {:api_version_mismatch, term()}

  @doc "The plugin API version this broker speaks."
  @spec api_version() :: pos_integer()
  def api_version, do: @api_version

  @doc """
  Runs `command` with `request` and returns the scanner id and its assessment.

  Options: `:timeout` in milliseconds (default #{@default_timeout}).
  """
  @spec run(command(), map(), keyword()) ::
          {:ok, %{scanner: String.t(), assessment: map()}} | {:error, reason()}
  def run({executable, args}, request, opts \\ []) when is_map(request) do
    timeout = Keyword.get(opts, :timeout, @default_timeout)

    case System.find_executable(executable) do
      nil -> {:error, :executable_not_found}
      path -> exchange(path, args, request, timeout)
    end
  end

  # The exchange runs in its own process: a scanner that dies before reading its
  # input closes the pipe and the port exits with :epipe, which must not take
  # the caller down with it.
  defp exchange(path, args, request, timeout) do
    parent = self()
    ref = make_ref()

    {_pid, monitor} =
      spawn_monitor(fn -> send(parent, {ref, talk(path, args, request, timeout)}) end)

    receive do
      {^ref, result} ->
        Process.demonitor(monitor, [:flush])
        parse(result)

      {:DOWN, ^monitor, :process, _pid, reason} ->
        {:error, {:crashed, reason}}
    end
  end

  defp talk(path, args, request, timeout) do
    Process.flag(:trap_exit, true)

    port =
      Port.open({:spawn_executable, path}, [
        :binary,
        :exit_status,
        :hide,
        args: args,
        line: @max_line
      ])

    body = request |> Map.put("api_version", @api_version) |> JSON.encode!()

    try do
      Port.command(port, [body, "\n"])
    rescue
      ArgumentError -> :closed
    end

    collect(port, nil, deadline(timeout))
  end

  defp collect(port, line, deadline) do
    receive do
      {^port, {:data, {:eol, data}}} -> collect(port, line || data, deadline)
      {^port, {:data, {:noeol, _chunk}}} -> {:error, :response_too_long}
      {^port, {:exit_status, 0}} -> {:ok, line}
      {^port, {:exit_status, status}} -> {:error, {:exit_status, status}}
      {:EXIT, ^port, _reason} -> {:error, :input_closed}
    after
      remaining(deadline) -> {:error, :timeout}
    end
  end

  defp parse({:ok, nil}), do: {:error, {:invalid_response, :empty}}

  defp parse({:ok, line}) do
    with {:ok, decoded} <- decode(line),
         :ok <- check_version(decoded),
         {:ok, scanner, assessment} <- extract(decoded) do
      {:ok, %{scanner: scanner, assessment: assessment}}
    end
  end

  defp parse({:error, _} = error), do: error

  defp decode(line) do
    case JSON.decode(String.trim(line)) do
      {:ok, %{} = decoded} -> {:ok, decoded}
      {:ok, _other} -> {:error, {:invalid_response, :not_an_object}}
      {:error, _} -> {:error, {:invalid_response, :not_json}}
    end
  end

  defp check_version(%{"api_version" => @api_version}), do: :ok
  defp check_version(%{"api_version" => other}), do: {:error, {:api_version_mismatch, other}}
  defp check_version(_), do: {:error, {:api_version_mismatch, nil}}

  defp extract(%{"scanner" => scanner, "assessment" => %{} = assessment})
       when is_binary(scanner),
       do: {:ok, scanner, assessment}

  defp extract(_), do: {:error, {:invalid_response, :missing_fields}}

  defp deadline(timeout), do: System.monotonic_time(:millisecond) + timeout

  defp remaining(deadline), do: max(deadline - System.monotonic_time(:millisecond), 0)
end
