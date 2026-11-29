defmodule WorkerAlertBroker.Criticality.Input do
  @moduledoc """
  Turns the external payload into the structs the assessment works on.

  This is the only place that knows the wire format, which is still a draft and
  will live in `contracts`. When it is defined, only this module changes.

  Payload (string keys):

      %{
        "alert" => %{"id" => "a1", "service_id" => "api", "type" => "unavailable"},
        "services" => [%{"id" => "api", "criticality" => "medium", "dependencies" => ["db"]}],
        "open_alerts" => [%{"id" => "a2", "service_id" => "db", "type" => "latency"}]
      }

  `criticality` defaults to `"medium"`, `dependencies` and `open_alerts` to empty,
  and an unrecognised alert `type` to `unknown`.
  """

  alias WorkerAlertBroker.Criticality.{Alert, Level, Service}

  @type parsed :: %{
          alert: Alert.t(),
          graph: %{String.t() => Service.t()},
          open_alerts: [Alert.t()]
        }

  @spec from_map(term()) :: {:ok, parsed()} | {:error, {:invalid, term()}}
  def from_map(payload) when is_map(payload) do
    with {:ok, alert} <- alert(Map.get(payload, "alert")),
         {:ok, services} <- collect(Map.get(payload, "services", []), :services, &service/1),
         {:ok, open_alerts} <-
           collect(Map.get(payload, "open_alerts", []), :open_alerts, &alert/1) do
      {:ok, %{alert: alert, graph: Map.new(services, &{&1.id, &1}), open_alerts: open_alerts}}
    end
  end

  def from_map(_), do: {:error, {:invalid, :payload}}

  defp alert(%{"id" => id, "service_id" => service_id} = data)
       when is_binary(id) and is_binary(service_id) do
    {:ok, %Alert{id: id, service_id: service_id, type: Alert.parse_type(data["type"])}}
  end

  defp alert(_), do: {:error, {:invalid, :alert}}

  defp service(%{"id" => id} = data) when is_binary(id) do
    with {:ok, criticality} <- criticality(id, Map.get(data, "criticality")),
         {:ok, dependencies} <- dependencies(id, Map.get(data, "dependencies")) do
      {:ok, %Service{id: id, criticality: criticality, dependencies: dependencies}}
    end
  end

  defp service(_), do: {:error, {:invalid, :service}}

  defp criticality(_id, nil), do: {:ok, :medium}

  defp criticality(id, value) do
    case Level.parse(value) do
      {:ok, level} -> {:ok, level}
      :error -> {:error, {:invalid, {:criticality, id}}}
    end
  end

  defp dependencies(_id, nil), do: {:ok, []}

  defp dependencies(id, list) when is_list(list) do
    if Enum.all?(list, &is_binary/1),
      do: {:ok, list},
      else: {:error, {:invalid, {:dependencies, id}}}
  end

  defp dependencies(id, _), do: {:error, {:invalid, {:dependencies, id}}}

  defp collect(list, _field, parse) when is_list(list) do
    list
    |> Enum.reduce_while({:ok, []}, fn item, {:ok, acc} ->
      case parse.(item) do
        {:ok, parsed} -> {:cont, {:ok, [parsed | acc]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, parsed} -> {:ok, Enum.reverse(parsed)}
      error -> error
    end
  end

  defp collect(_other, field, _parse), do: {:error, {:invalid, field}}
end
