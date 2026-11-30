defmodule WorkerAlertBroker.CriticalityTest do
  use ExUnit.Case, async: true

  alias WorkerAlertBroker.Criticality
  alias WorkerAlertBroker.Criticality.{Alert, Assessment, Service}

  defp service(id, criticality, dependencies \\ []),
    do: %Service{id: id, criticality: criticality, dependencies: dependencies}

  defp graph(services), do: Map.new(services, &{&1.id, &1})

  defp alert(service_id, type \\ :latency),
    do: %Alert{id: "a-#{service_id}", service_id: service_id, type: type}

  defp signals(%Assessment{reasons: reasons}), do: Enum.map(reasons, & &1.signal)

  describe "declared" do
    test "is the starting point and the only reason when nothing else applies" do
      result = Criticality.assess(alert("api"), graph([service("api", :high)]))

      assert result.level == :high
      assert result.reasons == [%{signal: :declared, level: :high}]
    end

    test "defaults to medium for a service outside the graph" do
      result = Criticality.assess(alert("ghost"), %{})

      assert result.level == :medium
      assert result.reasons == [%{signal: :declared, level: :medium, default: true}]
    end

    test "carries the assessment api version" do
      assert Criticality.assess(alert("x"), %{}).api_version == Assessment.api_version()
    end
  end

  describe "blast radius" do
    test "a critical dependent makes the service at least high" do
      g = graph([service("db", :low), service("checkout", :critical, ["db"])])

      result = Criticality.assess(alert("db"), g)

      assert result.level == :high

      assert List.last(result.reasons) ==
               %{signal: :blast_radius, via: "checkout", hops: 1, level: :high}
    end

    test "a critical dependent two hops away makes it at least medium" do
      g =
        graph([
          service("db", :low),
          service("orders", :low, ["db"]),
          service("checkout", :critical, ["orders"])
        ])

      result = Criticality.assess(alert("db"), g)

      assert result.level == :medium

      assert List.last(result.reasons) ==
               %{signal: :blast_radius, via: "checkout", hops: 2, level: :medium}
    end

    test "ignores dependents beyond two hops" do
      g =
        graph([
          service("db", :low),
          service("a", :low, ["db"]),
          service("b", :low, ["a"]),
          service("checkout", :critical, ["b"])
        ])

      assert Criticality.assess(alert("db"), g).level == :low
    end

    test "does not lower or repeat a level the service already has" do
      g = graph([service("db", :critical), service("web", :high, ["db"])])

      assert signals(Criticality.assess(alert("db"), g)) == [:declared]
    end

    test "a dependent that is not critical enough changes nothing" do
      g = graph([service("db", :medium), service("web", :high, ["db"])])

      result = Criticality.assess(alert("db"), g)

      assert result.level == :medium
      assert signals(result) == [:declared]
    end

    test "depending on a critical service does not raise the dependent" do
      g = graph([service("web", :low, ["db"]), service("db", :critical)])

      assert Criticality.assess(alert("web"), g).level == :low
    end

    test "breaks ties by distance and then by id" do
      g =
        graph([
          service("db", :low),
          service("zeta", :critical, ["db"]),
          service("alpha", :critical, ["db"])
        ])

      result = Criticality.assess(alert("db"), g)

      assert List.last(result.reasons).via == "alpha"
    end

    test "terminates on cycles and self dependencies" do
      g =
        graph([
          service("a", :low, ["b", "a"]),
          service("b", :critical, ["a"])
        ])

      assert Criticality.assess(alert("a"), g).level == :high
    end

    test "tolerates dependencies missing from the graph" do
      g = graph([service("a", :medium, ["missing"])])

      assert Criticality.assess(alert("a"), g).level == :medium
    end
  end

  describe "cascade" do
    setup do
      g =
        graph([
          service("api", :medium, ["db", "cache"]),
          service("web", :medium, ["api"]),
          service("db", :medium),
          service("cache", :medium),
          service("far", :medium, ["web"]),
          service("farther", :medium, ["far"])
        ])

      {:ok, graph: g}
    end

    test "two nearby services in alert raise one level", %{graph: g} do
      result = Criticality.assess(alert("api"), g, [alert("db"), alert("web")])

      assert result.level == :high

      assert List.last(result.reasons) ==
               %{signal: :cascade, services: ["db", "web"], level: :high}
    end

    test "one nearby service is not enough", %{graph: g} do
      assert Criticality.assess(alert("api"), g, [alert("db")]).level == :medium
    end

    test "counts a service once however many alerts it has", %{graph: g} do
      open = [alert("db"), %Alert{id: "other", service_id: "db", type: :latency}]

      assert Criticality.assess(alert("api"), g, open).level == :medium
    end

    test "ignores alerts on the service itself and on distant services", %{graph: g} do
      open = [alert("api"), alert("far"), alert("farther")]

      assert Criticality.assess(alert("api"), g, open).level == :medium
    end

    test "looks both up and down the graph", %{graph: g} do
      assert Criticality.assess(alert("api"), g, [alert("web"), alert("cache")]).level == :high
    end

    test "does not go past critical" do
      g = graph([service("a", :critical, ["b", "c"]), service("b", :low), service("c", :low)])

      result = Criticality.assess(alert("a"), g, [alert("b"), alert("c")])

      assert result.level == :critical
      assert signals(result) == [:declared]
    end
  end

  describe "alert type" do
    test "unavailable raises one level" do
      result = Criticality.assess(alert("api", :unavailable), graph([service("api", :medium)]))

      assert result.level == :high

      assert List.last(result.reasons) ==
               %{signal: :alert_type, type: :unavailable, level: :high}
    end

    for type <- [:error_rate, :latency, :saturation, :unknown] do
      test "#{type} does not change the level" do
        result = Criticality.assess(alert("api", unquote(type)), graph([service("api", :medium)]))

        assert result.level == :medium
      end
    end
  end

  test "applies the signals in order and stops reporting once at critical" do
    g =
      graph([
        service("db", :low),
        service("checkout", :critical, ["db"]),
        service("n1", :low, ["db"]),
        service("n2", :low, ["db"])
      ])

    result = Criticality.assess(alert("db", :unavailable), g, [alert("n1"), alert("n2")])

    # blast radius takes low to high, the cascade to critical, and the
    # unavailable alert has nowhere left to go, so it adds no reason.
    assert signals(result) == [:declared, :blast_radius, :cascade]
    assert Enum.map(result.reasons, & &1.level) == [:low, :high, :critical]
    assert result.level == :critical
  end

  describe "assess_payload/1" do
    test "returns a JSON-ready assessment" do
      payload = %{
        "alert" => %{"id" => "a1", "service_id" => "db", "type" => "unavailable"},
        "services" => [
          %{"id" => "db", "criticality" => "low"},
          %{"id" => "checkout", "criticality" => "critical", "dependencies" => ["db"]}
        ]
      }

      assert {:ok, result} = Criticality.assess_payload(payload)

      assert result == %{
               "api_version" => 1,
               "level" => "critical",
               "reasons" => [
                 %{"signal" => "declared", "level" => "low"},
                 %{
                   "signal" => "blast_radius",
                   "via" => "checkout",
                   "hops" => 1,
                   "level" => "high"
                 },
                 %{"signal" => "alert_type", "type" => "unavailable", "level" => "critical"}
               ]
             }

      assert is_binary(JSON.encode!(result))
    end

    test "marks the default for an unknown service as a boolean" do
      payload = %{"alert" => %{"id" => "a1", "service_id" => "ghost"}}

      assert {:ok, %{"reasons" => [%{"default" => true}]}} = Criticality.assess_payload(payload)
    end

    test "returns the input error" do
      assert Criticality.assess_payload(%{}) == {:error, {:invalid, :alert}}
    end
  end
end
