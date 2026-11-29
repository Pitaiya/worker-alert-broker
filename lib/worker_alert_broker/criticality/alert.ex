defmodule WorkerAlertBroker.Criticality.Alert do
  @moduledoc "An alert raised for a service."

  @types [:unavailable, :error_rate, :latency, :saturation, :unknown]

  @enforce_keys [:id, :service_id]
  defstruct [:id, :service_id, type: :unknown]

  @type type :: :unavailable | :error_rate | :latency | :saturation | :unknown
  @type t :: %__MODULE__{id: String.t(), service_id: String.t(), type: type()}

  @doc "Parses the string form of an alert type. Anything unrecognised is `:unknown`."
  @spec parse_type(term()) :: type()
  def parse_type(value) when is_binary(value) do
    Enum.find(@types, :unknown, &(Atom.to_string(&1) == value))
  end

  def parse_type(_), do: :unknown
end
