defmodule Velo.Capacity.EstimatorTest do
  use ExUnit.Case, async: true

  alias Velo.Capacity.Estimator

  test "returns positive recommendation with reasonable hardware" do
    result = Estimator.recommend(%{cpu_cores: 8, ram_gb: 16.0, nic_gbps: 1.0})

    assert result.recommended > 0
    assert result.conservative < result.recommended
    assert result.aggressive > result.recommended
  end
end
