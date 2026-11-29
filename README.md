# worker-alert-broker

Consome a fila de alertas e decide o que acionar. Em Elixir.

## Criticidade de um alerta

`WorkerAlertBroker.Criticality` interpreta um alerta: diz **quão crítico ele é e por quê**. O worker lê o resultado e decide o que acionar pela regra de negócio. A interpretação é uma função pura, sem I/O e sem regra de negócio, e todo sinal é determinístico e explicável.

```elixir
WorkerAlertBroker.Criticality.assess(alert, graph, open_alerts)
#=> %Assessment{level: :high, reasons: [%{signal: :declared, level: :low}, ...]}
```

Os sinais, nesta ordem:

1. **`declared`**: a `criticality` do serviço no `service.yaml` (`:medium` se o serviço não está no grafo).
2. **`blast_radius`**: quem depende do serviço o eleva. Um dependente a `h` saltos vale o próprio nível rebaixado `h` vezes: um dependente `critical` deixa o serviço em `high` no mínimo, e a dois saltos em `medium`. Só sobe, nunca desce.
3. **`cascade`**: dois ou mais serviços vizinhos (até 2 saltos, nos dois sentidos) com alertas abertos elevam um nível.
4. **`alert_type`**: um alerta `unavailable` eleva um nível.

O resultado nunca fica abaixo do nível declarado e nunca passa de `critical`. Só os sinais que mudaram o nível aparecem em `reasons`, depois do `declared`.

### Fronteira com o resto do sistema

O `contracts` ainda não define o formato. `Criticality.assess_payload/1` recebe o payload externo (chaves em string), converte pelo módulo `Criticality.Input`, avalia e devolve um mapa pronto para JSON. Quando o formato for definido, só o `Input` muda.

```elixir
Criticality.assess_payload(%{
  "alert" => %{"id" => "a1", "service_id" => "db", "type" => "unavailable"},
  "services" => [
    %{"id" => "db", "criticality" => "low"},
    %{"id" => "checkout", "criticality" => "critical", "dependencies" => ["db"]}
  ],
  "open_alerts" => []
})
#=> {:ok, %{"api_version" => 1, "level" => "critical", "reasons" => [...]}}
```

A avaliação leva `api_version` (hoje 1), para quem a consome conferir.

### Ainda não usa

Tráfego e erros (dependem do `ms-vigilant`), duração, recorrência e estado do serviço. Ficam para depois.

## Verificação

```sh
mix test --cover
mix format --check-formatted
```

Os testes incluem propriedades (`StreamData`) sobre grafos com ciclos. O `mix test --cover` falha se a cobertura ficar abaixo de 90%.
