defmodule Velo.Capacity.Estimator do
  @moduledoc """
  Estimates recommended concurrent sockets from hardware budgets.
  """

  @type input :: %{
          required(:cpu_cores) => pos_integer(),
          required(:ram_gb) => number(),
          required(:nic_gbps) => number(),
          optional(:avg_payload_bytes) => pos_integer(),
          optional(:msg_rate_per_socket) => number(),
          optional(:mem_per_socket_mb) => number(),
          optional(:cpu_per_socket_pct_core) => number(),
          optional(:net_overhead_factor) => number()
        }

  @defaults %{
    avg_payload_bytes: 350,
    msg_rate_per_socket: 1.5,
    mem_per_socket_mb: 0.075,
    cpu_per_socket_pct_core: 0.00045,
    net_overhead_factor: 1.25,
    reserve_ram_gb: 2.0,
    cpu_safety: 0.70,
    ram_safety: 0.80,
    net_safety: 0.75,
    global_safety: 0.90
  }

  @spec recommend(input()) :: map()
  def recommend(input) do
    cfg = Map.merge(@defaults, input)

    s_mem = by_memory(cfg)
    s_cpu = by_cpu(cfg)
    s_net = by_network(cfg)

    limiting =
      [memory: s_mem, cpu: s_cpu, network: s_net]
      |> Enum.min_by(fn {_k, v} -> v end)

    balanced = floor(min(s_mem, min(s_cpu, s_net)) * cfg.global_safety)

    %{
      recommended: max(balanced, 0),
      conservative: floor(balanced * 0.70),
      aggressive: floor(balanced * 1.15),
      limits: %{memory: s_mem, cpu: s_cpu, network: s_net},
      limiting_factor: elem(limiting, 0)
    }
  end

  defp by_memory(cfg) do
    available_ram_mb = max((cfg.ram_gb - cfg.reserve_ram_gb) * 1024, 0)
    floor((available_ram_mb / cfg.mem_per_socket_mb) * cfg.ram_safety)
  end

  defp by_cpu(cfg) do
    cpu_budget = cfg.cpu_cores * cfg.cpu_safety
    floor(cpu_budget / cfg.cpu_per_socket_pct_core)
  end

  defp by_network(cfg) do
    bytes_per_socket_s = cfg.avg_payload_bytes * cfg.msg_rate_per_socket * cfg.net_overhead_factor
    nic_bytes_s = cfg.nic_gbps * 1_000_000_000 / 8
    floor((nic_bytes_s / bytes_per_socket_s) * cfg.net_safety)
  end
end
