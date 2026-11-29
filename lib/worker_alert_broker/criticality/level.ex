defmodule WorkerAlertBroker.Criticality.Level do
  @moduledoc """
  The criticality scale: `:low < :medium < :high < :critical`.

  It matches the `criticality` field of a service's `service.yaml`.
  """

  @levels [:low, :medium, :high, :critical]
  @top length(@levels) - 1

  @type t :: :low | :medium | :high | :critical

  @doc "Every level, from lowest to highest."
  @spec all() :: [t()]
  def all, do: @levels

  @doc "Parses the string form used in `service.yaml` and in payloads."
  @spec parse(term()) :: {:ok, t()} | :error
  def parse(value) when is_binary(value) do
    case Enum.find(@levels, &(Atom.to_string(&1) == value)) do
      nil -> :error
      level -> {:ok, level}
    end
  end

  def parse(_), do: :error

  @doc "Position on the scale, from 0 (`:low`) to 3 (`:critical`)."
  @spec rank(t()) :: 0..3
  def rank(level), do: Enum.find_index(@levels, &(&1 == level))

  @doc "Moves `level` up by `steps`, stopping at `:critical`."
  @spec up(t(), non_neg_integer()) :: t()
  def up(level, steps \\ 1), do: shift(level, steps)

  @doc "Moves `level` down by `steps`, stopping at `:low`."
  @spec down(t(), non_neg_integer()) :: t()
  def down(level, steps), do: shift(level, -steps)

  @doc "The higher of two levels."
  @spec higher(t(), t()) :: t()
  def higher(a, b), do: if(rank(a) >= rank(b), do: a, else: b)

  defp shift(level, steps) do
    index = (rank(level) + steps) |> Kernel.max(0) |> Kernel.min(@top)
    Enum.at(@levels, index)
  end
end
