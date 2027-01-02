# SPDX-FileCopyrightText: 2022 Alembic Pty Ltd
#
# SPDX-License-Identifier: MIT

defmodule AshAuthentication.Phoenix.RouterTest do
  @moduledoc false
  use ExUnit.Case

  alias AshAuthentication.Phoenix.Plug, as: AuthPlug
  alias AshAuthentication.Phoenix.StrategyRouter

  test "sign_in_routes adds a route according to its scope" do
    route =
      AshAuthentication.Phoenix.Test.Router
      |> Phoenix.Router.routes()
      |> Enum.find(&(&1.path == "/sign-in"))

    {_, _, _, %{extra: %{session: session}}} = route.metadata.phoenix_live_view

    assert session ==
             {AshAuthentication.Phoenix.Router, :generate_session,
              [
                %{
                  "auth_routes_prefix" => "/auth",
                  "otp_app" => nil,
                  "overrides" => [AshAuthentication.Phoenix.Overrides.Default],
                  "path" => "/sign-in",
                  "register_path" => "/register",
                  "reset_path" => "/reset",
                  "gettext_fn" => nil,
                  "resources" => nil
                }
              ]}
  end

  test "generate_session/2 adds the guest actor, encrypted, only when one is set" do
    conn =
      Plug.Test.conn(:get, "/")
      |> Plug.Conn.put_private(:phoenix_endpoint, AshAuthentication.Phoenix.Test.Endpoint)
      |> Ash.PlugHelpers.set_actor(%Example.Accounts.Guest{})

    assert AshAuthentication.Phoenix.Router.generate_session(conn, %{"otp_app" => nil}) == %{
             "otp_app" => nil,
             "tenant" => nil,
             "context" => nil
           }

    session =
      conn
      |> AuthPlug.set_guest_actor(%Example.Accounts.Guest{})
      |> AshAuthentication.Phoenix.Router.generate_session(%{})

    assert is_binary(session["guest_actor"])
  end

  test "sign_in_route registers on_mount hooks and layout given as options" do
    route =
      AshAuthentication.Phoenix.Test.Router
      |> Phoenix.Router.routes()
      |> Enum.find(&(&1.path == "/sign-in-on-mount"))

    {_, _, _, %{extra: extra}} = route.metadata.phoenix_live_view

    assert Enum.any?(
             extra.on_mount,
             &(&1.id == {AshAuthentication.Phoenix.Test.OnMountHook, :default})
           )

    assert extra.layout == {AshAuthentication.Phoenix.Test.HomeLive, :live}
  end

  test "sign_in_route loads signed-in subjects as the actor given as an option" do
    route =
      AshAuthentication.Phoenix.Test.Router
      |> Phoenix.Router.routes()
      |> Enum.find(&(&1.path == "/sign-in-as-loader"))

    {_, _, _, %{extra: extra}} = route.metadata.phoenix_live_view

    assert Enum.any?(
             extra.on_mount,
             &(&1.id ==
                 {AshAuthentication.Phoenix.LiveSession,
                  {:default, actor: %Example.Accounts.SessionLoader{}}})
           )
  end

  test "totp_2fa_route registers on_mount hooks and layout given as options" do
    route =
      AshAuthentication.Phoenix.Test.Router
      |> Phoenix.Router.routes()
      |> Enum.find(&(&1.path == "/totp-2fa-on-mount"))

    {_, _, _, %{extra: extra}} = route.metadata.phoenix_live_view

    assert Enum.any?(
             extra.on_mount,
             &(&1.id == {AshAuthentication.Phoenix.Test.OnMountHook, :default})
           )

    assert extra.layout == {AshAuthentication.Phoenix.Test.HomeLive, :live}
  end

  test "auth_routes resolves controller and not_found_plug aliases" do
    scoped =
      Phoenix.Router.route_info(AshAuthentication.Phoenix.Test.Router, "GET", "/auth/x", nil)

    assert scoped.plug == StrategyRouter
    assert scoped.plug_opts[:controller] == AshAuthentication.Phoenix.Test.AuthController
    assert scoped.plug_opts[:not_found_plug] == nil

    aliased =
      Phoenix.Router.route_info(
        AshAuthentication.Phoenix.Test.Router,
        "GET",
        "/aliased/auth/x",
        nil
      )

    assert aliased.plug == StrategyRouter
    assert aliased.plug_opts[:path] == "/aliased/auth"
    assert aliased.plug_opts[:controller] == AshAuthentication.Phoenix.Test.AuthController
    assert aliased.plug_opts[:not_found_plug] == AshAuthentication.Phoenix.Test.NotFoundPlug
  end

  test "oauth2/oidc callback routes accept both GET and POST" do
    by_path =
      %{resources: [Example.Accounts.User]}
      |> StrategyRouter.__formatted_routes__()
      |> Enum.filter(&(&1.label =~ ~r/:callback/))
      |> Enum.group_by(& &1.path, & &1.verb)

    refute by_path == %{}

    assert Enum.any?(by_path, fn {_path, verbs} -> "GET" in verbs and "POST" in verbs end),
           "expected an oauth callback path to accept both GET and POST, got: #{inspect(by_path)}"
  end

  test "sign_in_routes respects the inherited router scope" do
    routes = Phoenix.Router.routes(AshAuthentication.Phoenix.Test.Router)

    route = Enum.find(routes, &(&1.path == "/nested/sign-in"))

    {_, _, _, %{extra: %{session: session}}} = route.metadata.phoenix_live_view

    assert session ==
             {AshAuthentication.Phoenix.Router, :generate_session,
              [
                %{
                  "auth_routes_prefix" => "/nested/auth",
                  "otp_app" => nil,
                  "overrides" => [AshAuthentication.Phoenix.Overrides.Default],
                  "path" => "/nested/sign-in",
                  "register_path" => "/nested/register",
                  "reset_path" => "/nested/reset",
                  "gettext_fn" => nil,
                  "resources" => nil
                }
              ]}

    assert Enum.find(routes, &(&1.path == "/nested/reset")),
           "reset route should be at /nested/reset, not /nested/nested/reset"

    assert Enum.find(routes, &(&1.path == "/nested/register")),
           "register route should be at /nested/register, not /nested/nested/register"
  end

  test "sign_in_routes respects unscoped" do
    route =
      AshAuthentication.Phoenix.Test.Router
      |> Phoenix.Router.routes()
      |> Enum.find(&(&1.path == "/unscoped/sign-in"))

    {_, _, _, %{extra: %{session: session}}} = route.metadata.phoenix_live_view

    assert session ==
             {AshAuthentication.Phoenix.Router, :generate_session,
              [
                %{
                  "auth_routes_prefix" => "/auth",
                  "otp_app" => nil,
                  "overrides" => [AshAuthentication.Phoenix.Overrides.Default],
                  "path" => "/unscoped/sign-in",
                  "register_path" => "/register",
                  "reset_path" => "/reset",
                  "gettext_fn" => nil,
                  "resources" => nil
                }
              ]}
  end

  describe "path parameter bindings" do
    defmodule CapturingController do
      @moduledoc false
      def call(conn, dispatch_args) do
        send(self(), {:dispatched, conn, dispatch_args})
        conn
      end
    end

    test "binds `:name` segments into path_params and params" do
      conn =
        :get
        |> Plug.Test.conn("/user/sso/abc-123/request")
        |> Map.put(:path_info, ["user", "sso", "abc-123", "request"])

      StrategyRouter.call(conn,
        resources: [Example.Accounts.User],
        controller: CapturingController
      )

      assert_received {:dispatched, dispatched_conn, {:user, :sso, :request}}
      assert dispatched_conn.path_params["connection_id"] == "abc-123"
      assert dispatched_conn.params["connection_id"] == "abc-123"
    end
  end

  describe "auth_routes filtering" do
    @endpoint AshAuthentication.Phoenix.Test.Endpoint

    setup do
      {:ok, conn: Phoenix.ConnTest.build_conn()}
    end

    defp route_exists?(conn, base_path, method, strategy_path) do
      path = "#{base_path}/user/#{strategy_path}"
      result = Phoenix.ConnTest.dispatch(conn, @endpoint, method, path, nil)
      result.status != 404
    rescue
      FunctionClauseError -> true
    end

    test "only option includes only specified strategies", %{conn: conn} do
      base = "/auth-only"

      # password and github are in :only list - routes should exist
      assert route_exists?(conn, base, :post, "password/sign_in")
      assert route_exists?(conn, base, :get, "github")

      # auth0, slack, twitch, magic_link are NOT in :only list - routes should not exist
      refute route_exists?(conn, base, :get, "auth0")
      refute route_exists?(conn, base, :get, "slack")
      refute route_exists?(conn, base, :get, "twitch")
      refute route_exists?(conn, base, :post, "magic_link/request")
    end

    test "except option excludes specified strategies", %{conn: conn} do
      base = "/auth-except"

      # password, github, magic_link are NOT in :except list - routes should exist
      assert route_exists?(conn, base, :post, "password/sign_in")
      assert route_exists?(conn, base, :get, "github")
      assert route_exists?(conn, base, :post, "magic_link/request")

      # auth0, slack, twitch are in :except list - routes should not exist
      refute route_exists?(conn, base, :get, "auth0")
      refute route_exists?(conn, base, :get, "slack")
      refute route_exists?(conn, base, :get, "twitch")
    end

    test "unfiltered auth_routes includes all strategies", %{conn: conn} do
      base = "/auth"

      # All strategies should be accessible
      assert route_exists?(conn, base, :post, "password/sign_in")
      assert route_exists?(conn, base, :get, "github")
      assert route_exists?(conn, base, :post, "magic_link/request")
    end
  end
end
