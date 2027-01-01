# SPDX-FileCopyrightText: 2022 Alembic Pty Ltd
#
# SPDX-License-Identifier: MIT

defmodule AshAuthentication.Phoenix.ControllerTest do
  @moduledoc false
  use AshAuthentication.Phoenix.Test.ConnCase

  alias AshAuthentication.{Jwt, Phoenix.Controller, TokenResource.Actions}

  describe "AshAuthentication Controller" do
    test "sign-in renders", %{conn: conn} do
      assert_mount_render(conn, ~p"/sign-in", "Sign in")
    end

    test "register renders", %{conn: conn} do
      assert_mount_render(conn, ~p"/register", "Register")
    end

    test "reset renders", %{conn: conn} do
      assert_mount_render(conn, ~p"/reset", "Request magic link")
    end

    test "sign-out renders confirmation page", %{conn: conn} do
      conn = get(conn, ~p"/sign-out")
      assert html_response(conn, 200) =~ "Are you sure you want to sign out?"

      assert {:ok, _view, html} = live(conn)
      assert html =~ "Sign out"
      assert html =~ ~s(method="post")
      assert html =~ ~s(value="delete")
    end

    defp assert_mount_render(conn, path, response) do
      conn = get(conn, path)

      # assert unconnected mount renders
      assert html_response(conn, 200) =~ response

      # assert connected mount also renders
      assert {:ok, _view, html} = live(conn)
      assert html =~ response
      conn
    end

    test "register user with password", %{conn: conn} do
      strategy = AshAuthentication.Info.strategy!(Example.Accounts.User, :password)
      email = "register@email"
      password = "register.secret"

      conn = register_user(conn, strategy, email, password)

      assert html_response(conn, 200) =~ "Success"
      assert get_session(conn, :user) != nil
      assert Ash.CiString.value(conn.assigns.current_user.email) == email
    end

    test "register hands the sign in token over in a POST body", %{conn: conn} do
      strategy = AshAuthentication.Info.strategy!(Example.Accounts.User, :password)
      {:ok, lv, _html} = live(conn, ~p"/register")

      result = submit_register(lv, strategy, "register.post@email", "register.post.secret")

      assert is_binary(result), "expected no redirect, got: #{inspect(result)}"

      form = trigger_action_form(lv)
      assert form |> Floki.attribute("action") == ["/auth/user/password/sign_in_with_token"]
      assert form |> Floki.attribute("method") == ["post"]

      assert [token] =
               form
               |> Floki.find(~s{input[type="hidden"][name="token"]})
               |> Floki.attribute("value")

      assert {:ok, _claims} = Jwt.peek(token)
    end

    test "sign-in user with password", %{conn: conn} do
      strategy = AshAuthentication.Info.strategy!(Example.Accounts.User, :password)
      email = "sign.in@email"
      password = "sign.in.secret"
      create_user!(strategy, email, password)
      conn = sign_in_user(conn, strategy, email, password)

      assert html_response(conn, 200) =~ "Success"
      assert get_session(conn, :user) != nil
      assert Ash.CiString.value(conn.assigns.current_user.email) == email
    end

    test "sign-out user via DELETE", %{conn: conn} do
      strategy = AshAuthentication.Info.strategy!(Example.Accounts.User, :password)
      email = "sign.out@email"
      password = "sign.out.secret"
      create_user!(strategy, email, password)

      conn =
        conn
        |> sign_in_user(strategy, email, password)
        |> delete(~p"/sign-out")

      assert html_response(conn, 200) =~ "Signed out"
      assert get_session(conn, :user) == nil
    end

    test "GET sign-out does not clear session", %{conn: conn} do
      strategy = AshAuthentication.Info.strategy!(Example.Accounts.User, :password)
      email = "sign.out.get@email"
      password = "sign.out.get.secret"
      create_user!(strategy, email, password)

      conn =
        conn
        |> sign_in_user(strategy, email, password)
        |> get(~p"/sign-out")

      assert html_response(conn, 200) =~ "Are you sure you want to sign out?"
    end
  end

  describe "clear_session/2" do
    test "with the resources option it revokes only the sessions of the listed resources", %{
      conn: conn
    } do
      {user_jti, user_session} = signed_in_session(Example.Accounts.User, "clear-user@email")
      {admin_jti, admin_session} = signed_in_session(Example.Accounts.Admin, "clear-admin@email")

      conn =
        conn
        |> put_private(:phoenix_endpoint, AshAuthentication.Phoenix.Test.Endpoint)
        |> init_test_session(%{"user" => user_session, "admin" => admin_session})
        |> Controller.clear_session(resources: [Example.Accounts.Admin])

      assert Actions.jti_revoked?(Example.Accounts.Token, admin_jti)
      refute Actions.jti_revoked?(Example.Accounts.Token, user_jti)
      assert get_session(conn) == %{}
    end

    test "it rejects an unknown option", %{conn: conn} do
      assert_raise ArgumentError, fn ->
        Controller.clear_session(conn, resource: [Example.Accounts.User])
      end
    end
  end

  defp signed_in_session(resource, email) do
    resource
    |> Ash.Changeset.for_create(:register_with_password, %{
      email: email,
      password: "secure-password",
      password_confirmation: "secure-password"
    })
    |> Ash.create!()

    signed_in =
      resource
      |> Ash.Query.for_read(:sign_in_with_password, %{email: email, password: "secure-password"})
      |> Ash.read_one!()

    {:ok, %{"sub" => subject, "jti" => jti}} = Jwt.peek(signed_in.__metadata__.token)

    {jti, jti <> ":" <> subject}
  end

  defp register_user(conn, strategy, email, password) do
    {:ok, lv, _html} = live(conn, ~p"/register")
    submit_register(lv, strategy, email, password)
    post_trigger_action_form(conn, trigger_action_form(lv))
  end

  defp submit_register(lv, strategy, email, password) do
    lv
    |> form(~s{[action="/auth/user/password/register"]},
      user: %{
        strategy.identity_field => email,
        strategy.password_field => password,
        strategy.password_confirmation_field => password
      }
    )
    |> render_submit()
  end

  defp trigger_action_form(lv) do
    lv
    |> render()
    |> Floki.parse_fragment!()
    |> Floki.find("form[phx-trigger-action]")
  end

  defp post_trigger_action_form(conn, form) do
    params =
      for input <- Floki.find(form, "input"),
          into: %{},
          do: {Floki.attribute(input, "name") |> hd(), Floki.attribute(input, "value") |> hd()}

    post(conn, form |> Floki.attribute("action") |> hd(), params)
  end

  defp sign_in_user(conn, strategy, email, password) do
    conn = get(conn, ~p"/sign-in")
    {:ok, lv, _html} = live(conn)

    lv
    |> form(~s{[action="/auth/user/password/sign_in"]},
      user: %{
        strategy.identity_field => email,
        strategy.password_field => password
      }
    )
    |> render_submit()

    form =
      lv
      |> render()
      |> Floki.parse_fragment!()
      |> Floki.find("form[phx-trigger-action]")

    params =
      for input <- Floki.find(form, "input"),
          into: %{},
          do: {Floki.attribute(input, "name") |> hd(), Floki.attribute(input, "value") |> hd()}

    post(conn, form |> Floki.attribute("action") |> hd(), params)
  end

  defp create_user!(strategy, email, password) do
    Example.Accounts.User
    |> Ash.Changeset.for_create(:register_with_password, %{
      strategy.identity_field => email,
      strategy.password_field => password,
      strategy.password_confirmation_field => password
    })
    |> Ash.create!()
  end
end
