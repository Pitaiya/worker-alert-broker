defmodule WorkerAlertBroker.Criticality.InputTest do
  use ExUnit.Case, async: true

  alias WorkerAlertBroker.Criticality.{Alert, Input, Service}

  @alert %{"id" => "a1", "service_id" => "api", "type" => "unavailable"}

  test "parses a full payload" do
    payload = %{
      "alert" => @alert,
      "services" => [
        %{"id" => "api", "criticality" => "high", "dependencies" => ["db"]},
        %{"id" => "db", "criticality" => "critical"}
      ],
      "open_alerts" => [%{"id" => "a2", "service_id" => "db", "type" => "latency"}]
    }

    assert {:ok, parsed} = Input.from_map(payload)

    assert parsed.alert == %Alert{id: "a1", service_id: "api", type: :unavailable}

    assert parsed.graph == %{
             "api" => %Service{id: "api", criticality: :high, dependencies: ["db"]},
             "db" => %Service{id: "db", criticality: :critical, dependencies: []}
           }

    assert parsed.open_alerts == [%Alert{id: "a2", service_id: "db", type: :latency}]
  end

  test "defaults the optional parts" do
    payload = %{
      "alert" => %{"id" => "a1", "service_id" => "api"},
      "services" => [%{"id" => "api"}]
    }

    assert {:ok, parsed} = Input.from_map(payload)

    assert parsed.alert.type == :unknown
    assert parsed.graph["api"] == %Service{id: "api", criticality: :medium, dependencies: []}
    assert parsed.open_alerts == []
  end

  test "defaults services and open alerts when absent" do
    assert {:ok, %{graph: graph, open_alerts: []}} = Input.from_map(%{"alert" => @alert})
    assert graph == %{}
  end

  test "treats an unrecognised alert type as unknown" do
    assert Alert.parse_type("meltdown") == :unknown
    assert Alert.parse_type(nil) == :unknown
  end

  test "rejects a payload that is not a map" do
    assert Input.from_map("nope") == {:error, {:invalid, :payload}}
  end

  test "rejects a missing or malformed alert" do
    assert Input.from_map(%{}) == {:error, {:invalid, :alert}}
    assert Input.from_map(%{"alert" => %{"id" => "a1"}}) == {:error, {:invalid, :alert}}

    assert Input.from_map(%{"alert" => %{"id" => 1, "service_id" => "x"}}) ==
             {:error, {:invalid, :alert}}
  end

  test "rejects malformed services" do
    assert Input.from_map(%{"alert" => @alert, "services" => "api"}) ==
             {:error, {:invalid, :services}}

    assert Input.from_map(%{"alert" => @alert, "services" => [%{"criticality" => "low"}]}) ==
             {:error, {:invalid, :service}}
  end

  test "rejects an unknown criticality and names the service" do
    payload = %{"alert" => @alert, "services" => [%{"id" => "api", "criticality" => "urgent"}]}

    assert Input.from_map(payload) == {:error, {:invalid, {:criticality, "api"}}}
  end

  test "rejects malformed dependencies and names the service" do
    for bad <- ["db", [1], [["db"]]] do
      payload = %{"alert" => @alert, "services" => [%{"id" => "api", "dependencies" => bad}]}

      assert Input.from_map(payload) == {:error, {:invalid, {:dependencies, "api"}}}
    end
  end

  test "rejects malformed open alerts" do
    assert Input.from_map(%{"alert" => @alert, "open_alerts" => [%{"id" => "x"}]}) ==
             {:error, {:invalid, :alert}}

    assert Input.from_map(%{"alert" => @alert, "open_alerts" => "x"}) ==
             {:error, {:invalid, :open_alerts}}
  end
end
