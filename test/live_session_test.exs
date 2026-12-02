# SPDX-FileCopyrightText: 2022 Alembic Pty Ltd
#
# SPDX-License-Identifier: MIT

defmodule AshAuthentication.Phoenix.LiveSessionTest do
  @moduledoc false

  use ExUnit.Case, async: false
  import Plug.Test, only: [conn: 2, init_test_session: 2]
  alias Ash.Scope.ToOpts
  alias AshAuthentication.{Jwt, Phoenix.LiveSession, TokenResource.Actions}
  alias AshAuthentication.Phoenix.Plug, as: AuthPlug

  describe "on_mount with multiple authenticated resources" do
    test "loads first resource when only user credentials present" do
      user =
        Example.Accounts.User
        |> Ash.Changeset.for_create(:register_with_password, %{
          email: "user-test1@example.com",
          password: "secure-password",
          password_confirmation: "secure-password"
        })
        |> Ash.create!()

      subject = AshAuthentication.user_to_subject(user)

      # Add JTI prefix since User resource uses session_identifier(:jti)
      jti_subject = "fake-jti:#{subject}"

      session = %{
        "user" => jti_subject
      }

      socket = build_socket()
      {:cont, result_socket} = LiveSession.on_mount(:default, %{}, session, socket)

      assert result_socket.assigns.current_user.id == user.id
      assert Map.get(result_socket.assigns, :current_admin) == nil
    end

    test "loads second resource when only admin credentials present" do
      admin =
        Example.Accounts.Admin
        |> Ash.Changeset.for_create(:register_with_password, %{
          email: "admin-test2@example.com",
          password: "secure-password",
          password_confirmation: "secure-password"
        })
        |> Ash.create!()

      admin_subject = "fake-jti:#{AshAuthentication.user_to_subject(admin)}"

      session = %{
        "admin" => admin_subject
      }

      socket = build_socket()
      {:cont, result_socket} = LiveSession.on_mount(:default, %{}, session, socket)

      assert result_socket.assigns.current_admin.id == admin.id
      assert Map.get(result_socket.assigns, :current_user) == nil
    end

    test "loads both resources when both credentials present" do
      user =
        Example.Accounts.User
        |> Ash.Changeset.for_create(:register_with_password, %{
          email: "user-test3@example.com",
          password: "secure-password",
          password_confirmation: "secure-password"
        })
        |> Ash.create!()

      admin =
        Example.Accounts.Admin
        |> Ash.Changeset.for_create(:register_with_password, %{
          email: "admin-test3@example.com",
          password: "secure-password",
          password_confirmation: "secure-password"
        })
        |> Ash.create!()

      user_subject = "fake-jti:#{AshAuthentication.user_to_subject(user)}"
      admin_subject = "fake-jti:#{AshAuthentication.user_to_subject(admin)}"

      session = %{
        "user" => user_subject,
        "admin" => admin_subject
      }

      socket = build_socket()
      {:cont, result_socket} = LiveSession.on_mount(:default, %{}, session, socket)

      assert result_socket.assigns.current_user.id == user.id
      assert result_socket.assigns.current_admin.id == admin.id
    end

    test "loads no resources when session is empty" do
      session = %{}

      socket = build_socket()
      {:cont, result_socket} = LiveSession.on_mount(:default, %{}, session, socket)

      assert Map.get(result_socket.assigns, :current_user) == nil
      assert Map.get(result_socket.assigns, :current_admin) == nil
    end

    test "loads no resources when credentials are invalid" do
      session = %{
        "user" => "fake-jti:user?id=nonexistent-id",
        "admin" => "fake-jti:admin?id=another-nonexistent-id"
      }

      socket = build_socket()
      {:cont, result_socket} = LiveSession.on_mount(:default, %{}, session, socket)

      assert Map.get(result_socket.assigns, :current_user) == nil
      assert Map.get(result_socket.assigns, :current_admin) == nil
    end

    test "assigns nil when no credentials are present" do
      socket = build_socket()
      {:cont, result_socket} = LiveSession.on_mount(:default, %{}, %{}, socket)

      assert Map.fetch!(result_socket.assigns, :current_user) == nil
      assert Map.fetch!(result_socket.assigns, :current_admin) == nil
    end

    test "loads valid resource and skips invalid one (user valid, admin invalid)" do
      user =
        Example.Accounts.User
        |> Ash.Changeset.for_create(:register_with_password, %{
          email: "user-test6@example.com",
          password: "secure-password",
          password_confirmation: "secure-password"
        })
        |> Ash.create!()

      user_subject = "fake-jti:#{AshAuthentication.user_to_subject(user)}"

      session = %{
        "user" => user_subject,
        "admin" => "fake-jti:admin?id=nonexistent-id"
      }

      socket = build_socket()
      {:cont, result_socket} = LiveSession.on_mount(:default, %{}, session, socket)

      assert result_socket.assigns.current_user.id == user.id
      assert Map.get(result_socket.assigns, :current_admin) == nil
    end

    test "loads valid resource and skips invalid one (admin valid, user invalid)" do
      admin =
        Example.Accounts.Admin
        |> Ash.Changeset.for_create(:register_with_password, %{
          email: "admin-test7@example.com",
          password: "secure-password",
          password_confirmation: "secure-password"
        })
        |> Ash.create!()

      admin_subject = "fake-jti:#{AshAuthentication.user_to_subject(admin)}"

      session = %{
        "user" => "fake-jti:user?id=nonexistent-id",
        "admin" => admin_subject
      }

      socket = build_socket()
      {:cont, result_socket} = LiveSession.on_mount(:default, %{}, session, socket)

      assert result_socket.assigns.current_admin.id == admin.id
      assert Map.get(result_socket.assigns, :current_user) == nil
    end
  end

  describe "on_mount with a scope module" do
    test "wraps each loaded subject in a scope assign" do
      user =
        Example.Accounts.User
        |> Ash.Changeset.for_create(:register_with_password, %{
          email: "scope-user@example.com",
          password: "secure-password",
          password_confirmation: "secure-password"
        })
        |> Ash.create!()

      session = %{
        "user" => "fake-jti:#{AshAuthentication.user_to_subject(user)}",
        "scope" => Example.Accounts.Scope
      }

      socket = build_socket()
      {:cont, result_socket} = LiveSession.on_mount(:default, %{}, session, socket)

      scope = result_socket.assigns.current_user_scope
      assert %Example.Accounts.Scope{} = scope
      assert scope.actor.id == user.id
      assert {:ok, actor} = ToOpts.get_actor(scope)
      assert actor.id == user.id
    end

    test "assigns an anonymous scope when the subject is absent" do
      session = %{"scope" => Example.Accounts.Scope}

      socket = build_socket()
      {:cont, result_socket} = LiveSession.on_mount(:default, %{}, session, socket)

      assert %Example.Accounts.Scope{actor: nil} = result_socket.assigns.current_user_scope
    end

    test "does not assign scopes when no scope module is provided" do
      session = %{"user" => "fake-jti:user?id=nonexistent-id"}

      socket = build_socket()
      {:cont, result_socket} = LiveSession.on_mount(:default, %{}, session, socket)

      refute Map.has_key?(result_socket.assigns, :current_user_scope)
    end

    test "assigns current_scope alias for the default_scope subject" do
      user =
        Example.Accounts.User
        |> Ash.Changeset.for_create(:register_with_password, %{
          email: "scope-alias-user@example.com",
          password: "secure-password",
          password_confirmation: "secure-password"
        })
        |> Ash.create!()

      session = %{
        "user" => "fake-jti:#{AshAuthentication.user_to_subject(user)}",
        "scope" => Example.Accounts.Scope,
        "default_scope" => "user"
      }

      socket = build_socket()
      {:cont, result_socket} = LiveSession.on_mount(:default, %{}, session, socket)

      assert result_socket.assigns.current_scope == result_socket.assigns.current_user_scope
      assert result_socket.assigns.current_scope.actor.id == user.id
    end

    test "does not assign current_scope without a default_scope subject" do
      session = %{"scope" => Example.Accounts.Scope}

      socket = build_socket()
      {:cont, result_socket} = LiveSession.on_mount(:default, %{}, session, socket)

      refute Map.has_key?(result_socket.assigns, :current_scope)
    end
  end

  describe "an actor set on the conn" do
    test "is carried into the session and read back on mount" do
      guest = %Example.Accounts.Guest{}
      session = LiveSession.generate_session(conn_with_actor(guest), :ash_authentication_phoenix)

      assert LiveSession.session_actor(build_socket(), session, "actor") == guest
    end

    test "leaves the session as it was when the conn has no actor" do
      session = LiveSession.generate_session(conn_with_actor(nil), :ash_authentication_phoenix)

      assert session == %{"tenant" => nil, "context" => nil}
      assert LiveSession.session_actor(build_socket(), session, "actor") == nil
      assert LiveSession.session_actor(build_socket(), session, "subject_actor") == nil
    end

    test "is left out when it is a record of an authenticated resource" do
      session =
        LiveSession.generate_session(
          conn_with_actor(%Example.Accounts.User{}),
          :ash_authentication_phoenix
        )

      refute Map.has_key?(session, "actor")
    end

    test "is the one from before set_scope, through each set_scope plug" do
      user = register_and_sign_in_user("conn-actor-scopes@example.com")
      {_jti, session_value} = session_identifier_for(user)
      guest = %Example.Accounts.Guest{}

      session =
        guest
        |> conn_with_actor()
        |> init_test_session(%{"user" => session_value})
        |> AuthPlug.load_from_session([])
        |> AuthPlug.set_scope(scope: Example.Accounts.Scope)
        |> AuthPlug.set_scope(scope: Example.Accounts.Scope, subject: :admin)
        |> LiveSession.generate_session(:ash_authentication_phoenix)

      assert LiveSession.session_actor(build_socket(), session, "actor") == guest
    end

    test "is the actor of scopes whose subject is absent" do
      guest = %Example.Accounts.Guest{}

      session =
        guest
        |> conn_with_actor()
        |> init_test_session(%{})
        |> AuthPlug.load_from_session(actor: %Example.Accounts.SessionLoader{})
        |> LiveSession.generate_session(
          :ash_authentication_phoenix,
          [],
          Example.Accounts.Scope,
          :user
        )

      {:cont, result_socket} = LiveSession.on_mount(:default, %{}, session, build_socket())

      assert result_socket.assigns.current_user == nil
      assert result_socket.assigns.current_user_scope.actor == guest
      assert result_socket.assigns.current_scope.actor == guest
    end

    test "signed-in subjects are loaded as the actor load_from_session was given" do
      user = register_and_sign_in_user("conn-actor-loader@example.com")
      {_jti, session_value} = session_identifier_for(user)

      session =
        %Example.Accounts.Guest{}
        |> conn_with_actor()
        |> init_test_session(%{"user" => session_value})
        |> AuthPlug.load_from_session(actor: %Example.Accounts.SessionLoader{})
        |> LiveSession.generate_session(:ash_authentication_phoenix)

      flush_reads()
      {:cont, result_socket} = LiveSession.on_mount(:default, %{}, session, build_socket())

      assert result_socket.assigns.current_user.id == user.id
      assert_received {:read, _action, %Example.Accounts.SessionLoader{}}
      refute_received {:read, _action, %Example.Accounts.Guest{}}
    end
  end

  describe "on_mount with a revoked `:jti` session" do
    test "does not load the user once the session's jti is revoked" do
      user = register_and_sign_in_user("revoked-jti-user@example.com")
      {jti, session_value} = session_identifier_for(user)

      session = %{"user" => session_value}

      socket = build_socket()
      {:cont, before_revocation} = LiveSession.on_mount(:default, %{}, session, socket)
      assert before_revocation.assigns.current_user.id == user.id

      :ok =
        Actions.revoke_jti(
          Example.Accounts.Token,
          jti,
          AshAuthentication.user_to_subject(user)
        )

      socket = build_socket()
      {:cont, after_revocation} = LiveSession.on_mount(:default, %{}, session, socket)

      assert Actions.jti_revoked?(Example.Accounts.Token, jti)
      assert after_revocation.assigns.current_user == nil
    end

    test "falls back to the actor set_scope replaced with the user" do
      user = register_and_sign_in_user("revoked-jti-guest@example.com")
      {jti, session_value} = session_identifier_for(user)
      guest = %Example.Accounts.Guest{}

      session =
        guest
        |> conn_with_actor()
        |> init_test_session(%{"user" => session_value})
        |> AuthPlug.load_from_session([])
        |> AuthPlug.set_scope(scope: Example.Accounts.Scope, default_scope?: true)
        |> LiveSession.generate_session(
          :ash_authentication_phoenix,
          [],
          Example.Accounts.Scope,
          :user
        )

      {:cont, before_revocation} = LiveSession.on_mount(:default, %{}, session, build_socket())
      assert before_revocation.assigns.current_scope.actor.id == user.id

      :ok =
        Actions.revoke_jti(
          Example.Accounts.Token,
          jti,
          AshAuthentication.user_to_subject(user)
        )

      {:cont, after_revocation} = LiveSession.on_mount(:default, %{}, session, build_socket())

      assert after_revocation.assigns.current_user == nil
      assert after_revocation.assigns.current_scope.actor == guest
    end

    test "still loads the user while the session's jti remains valid" do
      user = register_and_sign_in_user("live-jti-user@example.com")
      {_jti, session_value} = session_identifier_for(user)

      socket = build_socket()

      {:cont, result_socket} =
        LiveSession.on_mount(:default, %{}, %{"user" => session_value}, socket)

      assert result_socket.assigns.current_user.id == user.id
    end
  end

  describe "the resources option" do
    test "on_mount assigns only the listed resources and their scopes" do
      user = register_and_sign_in_user("resources-user@example.com")
      admin = register_and_sign_in_user("resources-admin@example.com", Example.Accounts.Admin)

      session = %{
        "user" => elem(session_identifier_for(user), 1),
        "admin" => elem(session_identifier_for(admin), 1),
        "scope" => Example.Accounts.Scope
      }

      {:cont, result_socket} =
        LiveSession.on_mount(
          {:default, resources: [Example.Accounts.User]},
          %{},
          session,
          build_socket()
        )

      assert result_socket.assigns.current_user.id == user.id
      assert result_socket.assigns.current_user_scope.actor.id == user.id
      refute Map.has_key?(result_socket.assigns, :current_admin)
      refute Map.has_key?(result_socket.assigns, :current_admin_scope)
    end

    test "opts/1 hands the resources to the hook and the session generator only" do
      opts = LiveSession.opts(resources: [Example.Accounts.User], on_mount: [Example.Hook])

      assert opts[:on_mount] == [
               {LiveSession, {:default, resources: [Example.Accounts.User]}},
               Example.Hook
             ]

      assert {LiveSession, :generate_session, [nil, [], nil, nil, [Example.Accounts.User]]} =
               opts[:session]

      refute Keyword.has_key?(opts, :resources)
    end

    test "generate_session/6 copies the session keys of the listed resources only" do
      conn =
        Plug.Test.conn(:get, "/")
        |> Plug.Test.init_test_session(%{"user" => "user-session", "admin" => "admin-session"})
        |> Plug.Conn.assign(:current_user, %Example.Accounts.User{})
        |> Plug.Conn.assign(:current_admin, %Example.Accounts.Admin{})

      session =
        LiveSession.generate_session(conn, :ash_authentication_phoenix, [], nil, nil, [
          Example.Accounts.User
        ])

      assert session["user"] == "user-session"
      refute Map.has_key?(session, "admin")
    end
  end

  defp register_and_sign_in_user(email, resource \\ Example.Accounts.User) do
    resource
    |> Ash.Changeset.for_create(:register_with_password, %{
      email: email,
      password: "secure-password",
      password_confirmation: "secure-password"
    })
    |> Ash.create!()

    resource
    |> Ash.Query.for_read(:sign_in_with_password, %{
      email: email,
      password: "secure-password"
    })
    |> Ash.read_one!()
  end

  defp session_identifier_for(user) do
    {:ok, %{"sub" => subject, "jti" => jti}} = Jwt.peek(user.__metadata__.token)
    {jti, jti <> ":" <> subject}
  end

  defp conn_with_actor(actor) do
    conn(:get, "/")
    |> Plug.Conn.put_private(:phoenix_endpoint, AshAuthentication.Phoenix.Test.Endpoint)
    |> Ash.PlugHelpers.set_actor(actor)
  end

  defp flush_reads do
    receive do
      {:read, _action, _actor} -> flush_reads()
    after
      0 -> :ok
    end
  end

  defp build_socket do
    %Phoenix.LiveView.Socket{
      endpoint: AshAuthentication.Phoenix.Test.Endpoint,
      assigns: %{
        __changed__: %{},
        flash: %{},
        otp_app: :ash_authentication_phoenix
      }
    }
  end
end
