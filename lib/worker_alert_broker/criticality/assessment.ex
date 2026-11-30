defmodule WorkerAlertBroker.Criticality.Assessment do
  @moduledoc """
  The result of assessing an alert: the effective level and the reasons behind it.

  `reasons` starts with the declared level and then lists, in order, each signal
  that changed the level. A reason is a map with a `:signal` and the `:level`
  reached after it was applied.
  """

  alias WorkerAlertBroker.Criticality.Level

  @api_version 1

  @enforce_keys [:level]
  defstruct [:level, reasons: [], api_version: @api_version]

  @type t :: %__MODULE__{level: Level.t(), reasons: [map()], api_version: pos_integer()}

  @doc "The assessment format version, for consumers to check."
  @spec api_version() :: pos_integer()
  def api_version, do: @api_version

  @doc "A JSON-ready map: string keys, atoms as strings."
  @spec to_map(t()) :: map()
  def to_map(%__MODULE__{} = assessment) do
    %{
      "api_version" => assessment.api_version,
      "level" => Atom.to_string(assessment.level),
      "reasons" => Enum.map(assessment.reasons, &stringify/1)
    }
  end

  defp stringify(%{} = map),
    do: Map.new(map, fn {key, value} -> {to_string(key), stringify(value)} end)

  defp stringify(list) when is_list(list), do: Enum.map(list, &stringify/1)
  defp stringify(value) when is_boolean(value) or is_nil(value), do: value
  defp stringify(value) when is_atom(value), do: Atom.to_string(value)
  defp stringify(value), do: value
end
