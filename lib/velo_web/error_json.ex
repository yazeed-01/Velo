defmodule VeloWeb.ErrorJSON do
  @moduledoc false

  def render(template, _assigns) do
    %{error: template}
  end
end