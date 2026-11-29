defmodule WorkerAlertBroker.Criticality.Service do
  @moduledoc """
  A service in the dependency graph: its declared criticality and the ids of the
  services it depends on.
  """

  alias WorkerAlertBroker.Criticality.Level

  @enforce_keys [:id]
  defstruct [:id, criticality: :medium, dependencies: []]

  @type t :: %__MODULE__{
          id: String.t(),
          criticality: Level.t(),
          dependencies: [String.t()]
        }
end
