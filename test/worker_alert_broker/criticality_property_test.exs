defmodule WorkerAlertBroker.CriticalityPropertyTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias WorkerAlertBroker.Criticality
  alias WorkerAlertBroker.Criticality.{Alert, Level, Service}

  @types [:unavailable, :error_rate, :latency, :saturation, :unknown]

  # Graphs of up to six services where every service may depend on any other,
  # itself included, so cycles are common.
  defp graph_gen do
    gen all(
          count <- integer(1..6),
          ids = Enum.map(0..(count - 1), &"s#{&1}"),
          services <- fixed_list(Enum.map(ids, &service_gen(&1, ids)))
        ) do
      Map.new(services, &{&1.id, &1})
    end
  end

  defp service_gen(id, ids) do
    gen all(
          level <- member_of(Level.all()),
          dependencies <- list_of(member_of(ids), max_length: 3)
        ) do
      %Service{id: id, criticality: level, dependencies: Enum.uniq(dependencies)}
    end
  end

  defp alert_gen(graph) do
    gen all(
          service_id <- member_of(Map.keys(graph)),
          type <- member_of(@types)
        ) do
      %Alert{id: "a-#{service_id}-#{type}", service_id: service_id, type: type}
    end
  end

  defp scenario_gen do
    gen all(
          graph <- graph_gen(),
          alert <- alert_gen(graph),
          open_alerts <- list_of(alert_gen(graph), max_length: 4)
        ) do
      {graph, alert, open_alerts}
    end
  end

  defp rank(assessment), do: Level.rank(assessment.level)

  property "never ends below the declared level and always ends on a valid level" do
    check all({graph, alert, open_alerts} <- scenario_gen()) do
      result = Criticality.assess(alert, graph, open_alerts)

      assert result.level in Level.all()
      assert rank(result) >= Level.rank(graph[alert.service_id].criticality)
    end
  end

  property "the reasons start with the declared level and end on the final level" do
    check all({graph, alert, open_alerts} <- scenario_gen()) do
      result = Criticality.assess(alert, graph, open_alerts)

      assert [%{signal: :declared} | rest] = result.reasons
      assert List.last(result.reasons).level == result.level
      assert Enum.all?(rest, &(&1.signal in [:blast_radius, :cascade, :alert_type]))
    end
  end

  property "raising any service's criticality never lowers the result" do
    check all(
            {graph, alert, open_alerts} <- scenario_gen(),
            id <- member_of(Map.keys(graph)),
            level <- member_of(Level.all())
          ) do
      before = Criticality.assess(alert, graph, open_alerts)
      raised = Level.higher(graph[id].criticality, level)
      graph = Map.update!(graph, id, &%{&1 | criticality: raised})

      assert rank(Criticality.assess(alert, graph, open_alerts)) >= rank(before)
    end
  end

  property "an extra open alert never lowers the result" do
    check all(
            {graph, alert, open_alerts} <- scenario_gen(),
            extra <- alert_gen(graph)
          ) do
      before = Criticality.assess(alert, graph, open_alerts)

      assert rank(Criticality.assess(alert, graph, [extra | open_alerts])) >= rank(before)
    end
  end

  property "the order of the open alerts does not matter" do
    check all({graph, alert, open_alerts} <- scenario_gen()) do
      assert Criticality.assess(alert, graph, open_alerts) ==
               Criticality.assess(alert, graph, Enum.reverse(open_alerts))
    end
  end
end
