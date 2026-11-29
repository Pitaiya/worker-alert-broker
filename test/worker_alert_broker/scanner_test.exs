defmodule WorkerAlertBroker.ScannerTest do
  use ExUnit.Case, async: true

  alias WorkerAlertBroker.Scanner

  @moduletag :tmp_dir

  # Stand-ins for a scanner gem: each reads one JSON line and answers as told.
  @echo ~S"""
  require "json"
  request = JSON.parse($stdin.gets)
  puts JSON.generate(
    "api_version" => 1,
    "scanner" => "critic-alerts",
    "assessment" => { "seen" => request.fetch("alert"), "version" => request["api_version"] }
  )
  """

  defp ruby(%{tmp_dir: dir}, source) do
    path = Path.join(dir, "scanner.rb")
    File.write!(path, source)
    {"ruby", [path]}
  end

  @request %{"alert" => %{"id" => "a1"}, "service" => %{"id" => "api"}, "related" => []}

  test "sends the request and returns the assessment", context do
    command = ruby(context, @echo)

    assert {:ok, %{scanner: "critic-alerts", assessment: assessment}} =
             Scanner.run(command, @request)

    assert assessment == %{"seen" => %{"id" => "a1"}, "version" => Scanner.api_version()}
  end

  test "rejects a scanner built for another api version", context do
    command =
      ruby(context, ~S|$stdin.gets; puts '{"api_version":2,"scanner":"x","assessment":{}}'|)

    assert Scanner.run(command, @request) == {:error, {:api_version_mismatch, 2}}
  end

  test "rejects a response without api_version", context do
    command = ruby(context, ~S|$stdin.gets; puts '{"scanner":"x","assessment":{}}'|)

    assert Scanner.run(command, @request) == {:error, {:api_version_mismatch, nil}}
  end

  test "rejects output that is not JSON", context do
    command = ruby(context, ~S|$stdin.gets; puts "oops"|)

    assert Scanner.run(command, @request) == {:error, {:invalid_response, :not_json}}
  end

  test "rejects a JSON value that is not an object", context do
    command = ruby(context, ~S|$stdin.gets; puts "[1]"|)

    assert Scanner.run(command, @request) == {:error, {:invalid_response, :not_an_object}}
  end

  test "rejects a response missing the assessment", context do
    command = ruby(context, ~S|$stdin.gets; puts '{"api_version":1,"scanner":"x"}'|)

    assert Scanner.run(command, @request) == {:error, {:invalid_response, :missing_fields}}
  end

  test "reports an empty response", context do
    command = ruby(context, ~S|$stdin.gets; exit 0|)

    assert Scanner.run(command, @request) == {:error, {:invalid_response, :empty}}
  end

  test "reports a failing scanner", context do
    command = ruby(context, ~S|$stdin.gets; exit 3|)

    assert Scanner.run(command, @request) == {:error, {:exit_status, 3}}
  end

  test "stops a scanner that takes too long", context do
    command = ruby(context, ~S|$stdin.gets; sleep 30|)

    assert Scanner.run(command, @request, timeout: 300) == {:error, :timeout}
  end

  test "survives a scanner that dies without reading its input", context do
    command = ruby(context, ~S|exit 0|)

    assert {:error, _reason} = Scanner.run(command, @request)
    assert Process.alive?(self())
  end

  test "reports a missing executable" do
    assert Scanner.run({"gem-critic-alerts-not-installed", []}, @request) ==
             {:error, :executable_not_found}
  end
end
