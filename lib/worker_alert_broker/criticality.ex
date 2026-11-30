defmodule WorkerAlertBroker.Criticality do
  @moduledoc """
  Interprets an alert: how critical is it, and why.

  `assess/3` is a pure function. It does no I/O and holds no business rules: it
  says how critical an alert is and lists the reasons, and the worker decides
  what to trigger. Every signal is deterministic and explainable.

  Signals, applied in this order:

    1. `:declared`: the service's own `criticality` (`:medium` when the service
       is not in the graph).
    2. `:blast_radius`: a service that depends on this one raises it. A
       dependent at `h` hops counts as its own level stepped down `h` times, so
       a `:critical` dependent makes this service at least `:high`, and a
       `:critical` dependent two hops away at least `:medium`. The level only
       ever goes up.
    3. `:cascade`: two or more other services near this one (up to 2 hops, in
       either direction) have open alerts. Raises one level.
    4. `:alert_type`: an `:unavailable` alert raises one level.

  The result never drops below the declared level and never passes `:critical`.
  Only signals that changed the level appear in the reasons, after `:declared`.

  The `graph` is `%{service_id => %Service{}}` and holds the services relevant to
  the alert. Dependencies and cycles outside it are tolerated.
  """

  alias WorkerAlertBroker.Criticality.{Alert, Assessment, Input, Level, Service}

  @blast_hops 2
  @cascade_hops 2
  @cascade_threshold 2
  @type_bump %{unavailable: 1}

  @type graph :: %{String.t() => Service.t()}

  @doc "Assesses `alert` against the service `graph` and the other `open_alerts`."
  @spec assess(Alert.t(), graph(), [Alert.t()]) :: Assessment.t()
  def assess(%Alert{} = alert, graph, open_alerts \\ []) when is_map(graph) do
    {level, reasons} =
      alert.service_id
      |> declared(graph)
      |> blast_radius(alert, graph)
      |> cascade(alert, graph, open_alerts)
      |> alert_type(alert)

    %Assessment{level: level, reasons: Enum.reverse(reasons)}
  end

  @doc """
  The boundary used by the broker: takes the external payload (string keys),
  assesses it and returns a JSON-ready map.
  """
  @spec assess_payload(map()) :: {:ok, map()} | {:error, {:invalid, term()}}
  def assess_payload(payload) do
    with {:ok, %{alert: alert, graph: graph, open_alerts: open_alerts}} <-
           Input.from_map(payload) do
      {:ok, alert |> assess(graph, open_alerts) |> Assessment.to_map()}
    end
  end

  defp declared(service_id, graph) do
    case Map.fetch(graph, service_id) do
      {:ok, %Service{criticality: level}} ->
        {level, [%{signal: :declared, level: level}]}

      :error ->
        {:medium, [%{signal: :declared, level: :medium, default: true}]}
    end
  end

  defp blast_radius({level, reasons}, alert, graph) do
    best =
      graph
      |> dependents()
      |> reach(alert.service_id, @blast_hops)
      |> Enum.map(fn {id, hops} -> {Level.down(graph[id].criticality, hops), hops, id} end)
      |> Enum.sort_by(fn {floor, hops, id} -> {-Level.rank(floor), hops, id} end)
      |> List.first()

    case best do
      {floor, hops, id} ->
        if Level.rank(floor) > Level.rank(level) do
          {floor, [%{signal: :blast_radius, via: id, hops: hops, level: floor} | reasons]}
        else
          {level, reasons}
        end

      nil ->
        {level, reasons}
    end
  end

  defp cascade({level, reasons}, alert, graph, open_alerts) do
    neighbours = graph |> neighbours() |> reach(alert.service_id, @cascade_hops)

    alerting =
      open_alerts
      |> Enum.map(& &1.service_id)
      |> Enum.uniq()
      |> Enum.filter(&Map.has_key?(neighbours, &1))
      |> Enum.sort()

    raise_when(length(alerting) >= @cascade_threshold, {level, reasons}, 1, %{
      signal: :cascade,
      services: alerting
    })
  end

  defp alert_type({level, reasons}, alert) do
    bump = Map.get(@type_bump, alert.type, 0)
    raise_when(bump > 0, {level, reasons}, bump, %{signal: :alert_type, type: alert.type})
  end

  defp raise_when(false, state, _steps, _reason), do: state

  defp raise_when(true, {level, reasons}, steps, reason) do
    case Level.up(level, steps) do
      ^level -> {level, reasons}
      raised -> {raised, [Map.put(reason, :level, raised) | reasons]}
    end
  end

  # service id => ids of the services that depend on it
  defp dependents(graph) do
    for {_id, %Service{id: id, dependencies: dependencies}} <- graph,
        dependency <- dependencies,
        reduce: %{} do
      acc -> Map.update(acc, dependency, [id], &[id | &1])
    end
  end

  # service id => ids it depends on or that depend on it
  defp neighbours(graph) do
    forward = Map.new(graph, fn {_id, %Service{id: id, dependencies: deps}} -> {id, deps} end)
    Map.merge(forward, dependents(graph), fn _id, deps, users -> deps ++ users end)
  end

  # Breadth-first: every id reachable from `start` within `max_hops`, with its
  # shortest distance. Tolerates cycles and ids missing from `adjacency`.
  defp reach(adjacency, start, max_hops) do
    adjacency |> expand([start], %{start => 0}, 1, max_hops) |> Map.delete(start)
  end

  defp expand(_adjacency, [], seen, _hop, _max_hops), do: seen
  defp expand(_adjacency, _frontier, seen, hop, max_hops) when hop > max_hops, do: seen

  defp expand(adjacency, frontier, seen, hop, max_hops) do
    next =
      frontier
      |> Enum.flat_map(&Map.get(adjacency, &1, []))
      |> Enum.uniq()
      |> Enum.reject(&Map.has_key?(seen, &1))

    expand(adjacency, next, Enum.reduce(next, seen, &Map.put(&2, &1, hop)), hop + 1, max_hops)
  end
end
