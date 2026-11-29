# worker-alert-broker

Consome a fila de alertas e decide o que acionar. Em Elixir.

## Scanners em Ruby

Para interpretar um alerta, o broker usa gems Ruby de scanner, como o `gem-critic-alerts` (ainda sem repo). A BEAM não carrega uma gem, então o scanner roda como um **processo do sistema**: o broker escreve uma linha de JSON no `stdin` e lê uma linha de JSON do `stdout`. Um processo atende um alerta.

```elixir
WorkerAlertBroker.Scanner.run({"gem-critic-alerts", []}, %{
  "alert" => alert,
  "service" => service,
  "related" => related
})
#=> {:ok, %{scanner: "critic-alerts", assessment: %{...}}} | {:error, reason}
```

- A requisição leva `api_version` (hoje 1). A resposta precisa trazer o mesmo `api_version`, `scanner` e `assessment`. Outra versão é recusada.
- O scanner **só interpreta** os dados que recebe: não faz I/O nem tem regra de negócio. Quem decide o que acionar é o broker.
- O formato de `alert`, `service`, `related` e `assessment` está em aberto e deve ir para `contracts`. O módulo repassa esses campos sem alterá-los.
- A gem não tem relação com o `parrot`, que roda só na CI.
- A imagem do broker precisa ter Ruby e a gem instalados.

Falhas voltam como `{:error, reason}` (`:executable_not_found`, `:timeout`, `{:exit_status, n}`, `{:api_version_mismatch, v}`, `{:invalid_response, motivo}` e outras) e nunca derrubam o processo que chamou.

## Verificação

```sh
mix test
mix format --check-formatted
```

Os testes usam Ruby como scanner falso, então precisam do `ruby` no `PATH`.
