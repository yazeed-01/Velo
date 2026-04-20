defmodule VeloWeb.Layouts do
  use Phoenix.Component
  import Plug.CSRFProtection

  embed_templates "layouts/*"
end
