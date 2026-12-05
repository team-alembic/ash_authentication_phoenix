# SPDX-FileCopyrightText: 2022 Alembic Pty Ltd
#
# SPDX-License-Identifier: MIT

defmodule AshAuthentication.Phoenix.Test.ErrorView do
  @moduledoc false
  @doc false
  def render(template, _), do: Phoenix.Controller.status_message_from_template(template)
end

defmodule AshAuthentication.Phoenix.Test.HomeLive do
  @moduledoc false
  use Phoenix.LiveView, layout: {__MODULE__, :live}

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, :count, 0)}
  end

  defp phx_vsn, do: Application.spec(:phoenix, :vsn)
  defp lv_vsn, do: Application.spec(:phoenix_live_view, :vsn)

  @doc false
  def render("live.html", assigns) do
    ~H"""
    <script src={"https://cdn.jsdelivr.net/npm/phoenix@#{phx_vsn()}/priv/static/phoenix.min.js"}>
    </script>
    <script src={"https://cdn.jsdelivr.net/npm/phoenix_live_view@#{lv_vsn()}/priv/static/phoenix_live_view.min.js"}>
    </script>
    <script>
      let liveSocket = new window.LiveView.LiveSocket("/live", window.Phoenix.Socket)
      liveSocket.connect()
    </script>
    <style>
      * { font-size: 1.1em; }
    </style>
    {@inner_content}
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    {@count}
    <button phx-click="inc">+</button>
    <button phx-click="dec">-</button>
    """
  end

  @impl true
  def handle_event("inc", _params, socket) do
    {:noreply, assign(socket, :count, socket.assigns.count + 1)}
  end

  def handle_event("dec", _params, socket) do
    {:noreply, assign(socket, :count, socket.assigns.count - 1)}
  end
end

defmodule AshAuthentication.Phoenix.Test.WebAuthnComponentsLive do
  @moduledoc false
  use Phoenix.LiveView, layout: {AshAuthentication.Phoenix.Test.HomeLive, :live}
  alias AshAuthentication.Phoenix.Components
  alias AshAuthentication.Phoenix.Test.WebAuthnHelpers

  @impl true
  def mount(_params, session, socket) do
    socket =
      socket
      |> assign(:auth_routes_prefix, session["auth_routes_prefix"] || "/auth")

    {:ok, socket}
  end

  @impl true
  def render(assigns) do
    # Render the top-level WebAuthn component with a mock strategy
    # Note: This requires the Strategy.WebAuthn struct to be available
    ~H"""
    <.live_component
      module={Components.WebAuthn}
      id="webauthn-test"
      strategy={webauthn_strategy()}
      auth_routes_prefix={@auth_routes_prefix}
    />
    """
  end

  defp webauthn_strategy do
    WebAuthnHelpers.mock_webauthn_strategy()
  end
end

defmodule Example.Accounts.SessionLoader do
  @moduledoc false
  defstruct []
end

defmodule Example.Accounts.Guest do
  @moduledoc false
  defstruct marker: "guest-actor-marker"
end

defmodule AshAuthentication.Phoenix.Test.OnMountHook do
  @moduledoc false
  @doc false
  def on_mount(:default, _params, _session, socket), do: {:cont, socket}
end

defmodule AshAuthentication.Phoenix.Test.Router do
  @moduledoc false
  alias AshAuthentication.Phoenix.Test.ComponentsLive
  use Phoenix.Router
  import Phoenix.LiveView.Router
  use AshAuthentication.Phoenix.Router

  pipeline :browser do
    plug(:accepts, ["html"])
    plug :fetch_session
    plug :fetch_live_flash
    plug :protect_from_forgery
    plug :put_secure_browser_headers

    plug :load_from_session
    plug :put_test_context
  end

  pipeline :as_guest do
    plug :set_guest_actor, %Example.Accounts.Guest{}
  end

  pipeline :with_conn_actor do
    plug :put_conn_actor
  end

  scope "/", AshAuthentication.Phoenix.Test do
    pipe_through [:browser, :as_guest]

    sign_in_route path: "/sign-in-as-guest", auth_routes_prefix: "/auth", as: :guest
  end

  scope "/", AshAuthentication.Phoenix.Test do
    pipe_through [:browser, :with_conn_actor]

    sign_in_route path: "/sign-in-with-conn-actor", auth_routes_prefix: "/auth", as: :conn_actor
  end

  @doc false
  def put_conn_actor(conn, _),
    do: Ash.PlugHelpers.set_actor(conn, %Example.Accounts.Guest{marker: "conn-actor"})

  scope "/", AshAuthentication.Phoenix.Test do
    pipe_through :browser

    sign_in_route register_path: "/register", reset_path: "/reset", auth_routes_prefix: "/auth"
    sign_out_route AuthController
    reset_route auth_routes_prefix: "/auth"
    auth_routes AuthController, Example.Accounts.User, path: "/auth"

    auth_routes AuthController, Example.Accounts.User,
      path: "/auth-only",
      only: [:password, :github]

    auth_routes AuthController, Example.Accounts.User,
      path: "/auth-except",
      except: [:auth0, :slack, :twitch]

    magic_sign_in_route(Example.Accounts.User, :magic_link, auth_routes_prefix: "/auth")

    magic_sign_in_route(Example.Accounts.User, :no_interaction,
      path: "/magic-no-interaction",
      auth_routes_prefix: "/auth",
      as: :magic_no_interaction
    )

    sign_in_route path: "/sign-in-filtered",
                  auth_routes_prefix: "/auth",
                  overrides: [AshAuthentication.Phoenix.Test.FilterInviteOverride],
                  as: :filtered

    sign_in_route path: "/sign-in-password-toggle",
                  register_path: "/register-password-toggle",
                  auth_routes_prefix: "/auth",
                  overrides: [
                    AshAuthentication.Phoenix.Test.PasswordToggleOverride,
                    AshAuthentication.Phoenix.Overrides.Default
                  ],
                  as: :password_toggle

    # on_mount and layout options for router_test
    sign_in_route path: "/sign-in-on-mount",
                  auth_routes_prefix: "/auth",
                  on_mount: [AshAuthentication.Phoenix.Test.OnMountHook],
                  layout: {AshAuthentication.Phoenix.Test.HomeLive, :live},
                  as: :on_mount_hooks

    sign_in_route path: "/sign-in-as-loader",
                  auth_routes_prefix: "/auth",
                  actor: %Example.Accounts.SessionLoader{},
                  as: :as_loader

    totp_2fa_route(Example.Accounts.User, :totp,
      path: "/totp-2fa-on-mount",
      auth_routes_prefix: "/auth",
      on_mount: [AshAuthentication.Phoenix.Test.OnMountHook],
      layout: {AshAuthentication.Phoenix.Test.HomeLive, :live},
      as: :totp_2fa_on_mount
    )

    # Custom LiveView for components testing
    sign_in_route path: "/custom_lv",
                  auth_routes_prefix: "/auth",
                  live_view: ComponentsLive,
                  as: :custom_lv

    # WebAuthn component testing
    sign_in_route path: "/webauthn_test",
                  auth_routes_prefix: "/auth",
                  live_view: AshAuthentication.Phoenix.Test.WebAuthnComponentsLive,
                  as: :webauthn_test

    # Gettext routes
    sign_in_route path: "/anmeldung",
                  auth_routes_prefix: "/auth",
                  gettext_fn: {AshAuthentication.Phoenix.Test.Gettext, :translate_test},
                  as: :gettext

    reset_route path: "/vergessen",
                auth_routes_prefix: "/auth",
                gettext_fn: {AshAuthentication.Phoenix.Test.Gettext, :translate_test},
                as: :gettext

    sign_in_route path: "/anmeldung_backend",
                  auth_routes_prefix: "/auth",
                  gettext_backend: {AshAuthentication.Phoenix.Test.Gettext, "test"},
                  as: :gettext_backend

    reset_route path: "/vergessen_backend",
                auth_routes_prefix: "/auth",
                gettext_backend: {AshAuthentication.Phoenix.Test.Gettext, "test"},
                as: :gettext_backend

    reset_route path: "/password-reset-custom-button",
                auth_routes_prefix: "/auth",
                overrides: [
                  AshAuthentication.Phoenix.Test.ResetButtonOverride,
                  AshAuthentication.Phoenix.Overrides.Default
                ],
                as: :custom_button
  end

  scope "/nested", AshAuthentication.Phoenix.Test do
    pipe_through :browser

    sign_in_route register_path: "/register",
                  reset_path: "/reset",
                  auth_routes_prefix: "/auth",
                  as: :nested

    sign_out_route AuthController, "/sign-out", as: :nested
    reset_route as: :nested
  end

  scope "/unscoped", AshAuthentication.Phoenix.Test do
    pipe_through :browser

    sign_in_route register_path: {:unscoped, "/register"},
                  reset_path: {:unscoped, "/reset"},
                  auth_routes_prefix: {:unscoped, "/auth"},
                  as: :unscoped

    sign_out_route AuthController, "/sign-out", as: :unscoped
    reset_route as: :unscoped
  end

  # auth_routes given module aliases (controller, not_found_plug) for router_test
  scope "/aliased" do
    pipe_through :browser

    alias AshAuthentication.Phoenix.Test.AuthController
    alias AshAuthentication.Phoenix.Test.NotFoundPlug

    auth_routes AuthController, Example.Accounts.User, path: "/auth", not_found_plug: NotFoundPlug
  end

  scope "/", AshAuthentication.Phoenix.Test do
    pipe_through(:browser)

    ash_authentication_live_session :test_session do
      live("/", HomeLive, :index)
    end
  end

  @doc false
  def put_test_context(conn, _) do
    case Application.get_env(:ash_authentication_phoenix, :test_context) do
      nil -> conn
      context -> Ash.PlugHelpers.set_context(conn, context)
    end
  end
end

defmodule AshAuthentication.Phoenix.Test.Endpoint do
  @moduledoc false
  use Phoenix.Endpoint, otp_app: :ash_authentication_phoenix

  @session_options [
    store: :cookie,
    key: "_webuilt_key",
    signing_salt: "c911QDW5",
    same_site: "Lax"
  ]

  socket "/live", Phoenix.LiveView.Socket, websocket: [connect_info: [session: @session_options]]

  plug Plug.Session, @session_options
  plug(AshAuthentication.Phoenix.Test.Router)
end
