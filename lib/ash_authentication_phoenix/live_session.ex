# SPDX-FileCopyrightText: 2022 Alembic Pty Ltd
#
# SPDX-License-Identifier: MIT

defmodule AshAuthentication.Phoenix.LiveSession do
  @moduledoc """
  Ensures that any loaded users which are present in a conn's assigns are also
  present in a live view socket's assigns.

  Typical usage is via the `ash_authentication_live_session/2` macro, but can also
  manually called like so:

  ```elixir
  scope "/", ExampleWeb do
    pipe_through(:browser)

    live_session :authenticated, on_mount: LiveSession, session: {LiveSession, :generate_session, []} do
      live "/", ExampleLive
    end
  end
  ```

  ## Actors of anonymous requests

  An actor set on the conn that is not a record of an authenticated resource,
  such as a guest actor an application gives anonymous visitors, is carried into
  the live session encrypted with the endpoint's secret, since the LiveView
  session is embedded in the page and only signed. A signed-in subject is never
  carried this way: the session holds its id, and it is loaded again on mount.

  In the live view, that actor is the actor signed-in subjects are loaded as and
  the actor of each `current_<subject_name>_scope` whose subject is absent, and
  the sign-in page's forms run their actions as it.
  """

  import Phoenix.Component, only: [assign: 3, assign_new: 3]
  import AshAuthentication.Phoenix.Components.Helpers
  alias AshAuthentication.{Info, Jwt, Phoenix.LiveSession, TokenResource.Actions}
  alias Phoenix.LiveView.Socket

  @doc """
  Assigns all subjects from their equivalent sessions, if they are not already assigned.

  This exists to power nested liveviews, which have the session available but
  do not automatically inherit any assigns.

  This does verify the token and confirm that it is not expired, but it
  bypasses the check for the token's presence in the token resource, even if
  you have configured AshAuthentication to
  `require_token_presence_for_authentication?`. This is because nested live views
  do not need to check *again* for this, as the `:load_from_session` plug already
  does this.

  Pass `:resources`, a list of authenticated resources, to assign only those.
  """
  @spec assign_new_resources(socket :: Phoenix.Socket.t(), session :: map()) :: Phoenix.Socket.t()
  def assign_new_resources(socket, session, opts \\ []) do
    otp_app =
      opts[:otp_app] || AshAuthentication.Phoenix.Components.Helpers.otp_app_from_socket(socket)

    AshAuthentication.Plug.Helpers.assign_new_resources(
      socket,
      session,
      &Phoenix.Component.assign_new/3,
      Keyword.put_new(opts, :otp_app, otp_app)
    )
  end

  @doc """
  Generate a live session wherein all subject assigns are copied from the conn
  into the socket.

  Options:
    * `:otp_app` - Set the otp app in which to search for authenticated resources.
    * `:resources` - A list of authenticated resources to load and assign, in
      place of every authenticated resource of the otp app. A resource which is
      not listed is neither assigned nor copied into the session, and a token
      whose subject names it does not verify.
    * `:scope` - A scope module (implementing `Ash.Scope.ToOpts`) to wrap each
      authenticated subject in. When set, a `current_<subject_name>_scope` assign
      is added to the socket alongside `current_<subject_name>`.
    * `:default_scope` - The subject name (e.g. `:user`) whose scope should also be
      assigned to the singular `current_scope`, exposing it under the assign
      Phoenix-idiomatic code expects. Requires `:scope`.
    * `:on_mount_prepend` - Same as `:on_mount`, but for hooks that need to be
      run before AshAuthenticationPhoenix's hooks.

  All other options are passed through to `live_session`, but with session and on_mount hooks
  added to set assigns for authenticated resources. Unlike `live_session`, this supports
  multiple MFAs provided for the `session` option. The produced sessions will be merged.
  """
  @spec ash_authentication_live_session(atom, opts :: Keyword.t()) :: Macro.t()
  defmacro ash_authentication_live_session(session_name \\ :ash_authentication, opts \\ [],
             do: block
           ) do
    opts =
      if Macro.quoted_literal?(opts) do
        Macro.prewalk(opts, &expand_alias(&1, __CALLER__))
      else
        opts
      end

    quote generated: true do
      opts = unquote(opts)
      opts = LiveSession.opts(opts)

      require Phoenix.LiveView.Router

      # credo:disable-for-next-line Credo.Check.Design.AliasUsage
      Phoenix.LiveView.Router.live_session unquote(session_name), opts do
        unquote(block)
      end
    end
  end

  defp expand_alias({:__aliases__, _, _} = alias, env),
    do: Macro.expand(alias, %{env | function: {:mount, 3}})

  defp expand_alias(other, _env), do: other

  @doc """
  Get options that should be passed to `live_session`.

  This is useful for integrating with other tools that require a custom `live_session`,
  like `beacon_live_admin`. For example:

  ```elixir
  beacon_live_admin AshAuthentication.Phoenix.LiveSession.opts(...beacon_opts) do
    ...
  end
  ```
  """
  def opts(custom_opts \\ []) do
    resources = custom_opts[:resources]

    on_mount =
      if resources,
        do: [{LiveSession, {:default, resources: resources}}],
        else: [LiveSession]

    session =
      {__MODULE__, :generate_session,
       [
         custom_opts[:otp_app],
         List.wrap(custom_opts[:session]),
         custom_opts[:scope],
         custom_opts[:default_scope],
         resources
       ]}

    opts =
      custom_opts
      |> Keyword.drop([:scope, :default_scope, :resources])
      |> Keyword.update(:on_mount, on_mount, &(on_mount ++ List.wrap(&1)))
      |> Keyword.put(:session, session)

    {otp_app, opts} = Keyword.pop(opts, :otp_app)

    opts =
      if otp_app do
        Keyword.update!(opts, :on_mount, &[{LiveSession, {:set_otp_app, otp_app}} | &1])
      else
        opts
      end

    {on_mount_prepend, opts} = Keyword.pop(opts, :on_mount_prepend)

    if on_mount_prepend do
      Keyword.update!(opts, :on_mount, &(List.wrap(on_mount_prepend) ++ &1))
    else
      opts
    end
  end

  @doc """
  Inspects the incoming session for any subject_name -> subject values and loads
  them into the socket's assigns.

  For example a session containing `{"user",
  "user?id=aa6c179c-ee75-4d49-8796-528c2981b396"}` becomes an assign called
  `current_user` with the loaded user as the value.

  `{:default, resources: resources}` does the same for the listed authenticated
  resources only, in place of every authenticated resource of the otp app.
  """
  @spec on_mount(
          atom | {:set_otp_app, atom} | {:default, [{:resources, [module]}]},
          %{required(String.t()) => any},
          %{required(String.t()) => any},
          Socket.t()
        ) ::
          {:cont | :halt, Socket.t()}
  def on_mount(action, _params, session, socket) do
    case action do
      {:set_otp_app, otp_app} ->
        {:cont, assign(socket, :otp_app, otp_app)}

      :default ->
        mount_default(session, socket, nil)

      {:default, opts} ->
        mount_default(session, socket, opts[:resources])

      _ ->
        {:cont, socket}
    end
  end

  # sobelow_skip ["DOS.StringToAtom"]
  defp mount_default(session, socket, resources) do
    tenant = socket.assigns[:current_tenant] || session["tenant"]

    socket =
      if tenant do
        assign_new(socket, :current_tenant, fn -> tenant end)
      else
        socket
      end

    context = session["context"] || %{}
    scope_module = session["scope"]
    default_scope_subject = session["default_scope"]
    anonymous_actor = session_actor(socket, session)
    opts = [tenant: tenant, context: context, actor: anonymous_actor]

    resources =
      resources || AshAuthentication.authenticated_resources(otp_app_from_socket(socket))

    resources
    |> Stream.map(
      &{&1, Info.authentication_tokens_require_token_presence_for_authentication?(&1),
       to_string(Info.authentication_subject_name!(&1))}
    )
    |> Enum.reduce_while(socket, fn
      {resource, true, subject_name}, socket ->
        current_subject_name = String.to_atom("current_#{subject_name}")
        token_resource = Info.authentication_tokens_token_resource!(resource)
        session_key = "#{subject_name}_token"

        with token when is_binary(token) <-
               session[session_key],
             {:ok, %{"sub" => subject, "jti" => jti} = claims, _}
             when not is_map_key(claims, "act") <- Jwt.verify(token, resources, opts),
             {:ok, [_]} <-
               Actions.get_token(token_resource, %{"jti" => jti, "purpose" => "user"}, opts) do
          {:cont, assign_user(socket, current_subject_name, subject, resource, opts)}
        else
          _ ->
            {:cont, assign_new(socket, current_subject_name, fn -> nil end)}
        end

      {resource, false, subject_name}, socket ->
        current_subject_name = String.to_atom("current_#{subject_name}")

        with subject when is_binary(subject) <- session[subject_name],
             {:ok, jti, subject} <- split_identifier(subject, resource),
             :ok <- validate_session_jti(resource, jti, opts) do
          {:cont, assign_user(socket, current_subject_name, subject, resource, opts)}
        else
          _ ->
            {:cont, assign_new(socket, current_subject_name, fn -> nil end)}
        end
    end)
    |> maybe_assign_scopes(
      resources,
      scope_module,
      tenant,
      default_scope_subject,
      anonymous_actor
    )
    |> then(&{:cont, &1})
  end

  defp maybe_assign_scopes(socket, _resources, nil, _tenant, _default_scope_subject, _actor),
    do: socket

  defp maybe_assign_scopes(socket, resources, scope_module, tenant, default_scope_subject, actor) do
    Enum.reduce(
      resources,
      socket,
      &assign_scope(&2, &1, scope_module, tenant, default_scope_subject, actor)
    )
  end

  # sobelow_skip ["DOS.StringToAtom"]
  defp assign_scope(
         socket,
         resource,
         scope_module,
         tenant,
         default_scope_subject,
         anonymous_actor
       ) do
    subject_name = to_string(Info.authentication_subject_name!(resource))
    current_subject_name = String.to_atom("current_#{subject_name}")
    scope_name = String.to_atom("current_#{subject_name}_scope")

    actor = socket.assigns[current_subject_name] || anonymous_actor
    scope = struct(scope_module, %{actor: actor, tenant: tenant})
    socket = assign_new(socket, scope_name, fn -> scope end)

    if default_scope_subject == subject_name do
      assign_new(socket, :current_scope, fn -> scope end)
    else
      socket
    end
  end

  @doc """
  Supplements the session with any `current_X` assigns which are authenticated
  resource records from the conn.

  Given a list of `resources`, only the records of those resources are added.
  """
  @spec generate_session(
          Plug.Conn.t(),
          atom | [atom],
          additional_hooks :: [mfa],
          module | nil,
          atom | nil,
          [module] | nil
        ) ::
          %{
            required(String.t()) => String.t()
          }
  def generate_session(
        conn,
        otp_app \\ nil,
        additional_hooks \\ [],
        scope_module \\ nil,
        default_scope_subject \\ nil,
        resources \\ nil
      ) do
    resources =
      resources ||
        AshAuthentication.authenticated_resources(
          otp_app || conn.assigns[:otp_app] || conn.private.phoenix_endpoint.config(:otp_app)
        )

    acc =
      Enum.reduce(additional_hooks, %{}, fn {m, f, a}, acc ->
        Map.merge(acc, apply(m, f, [conn | a]) || %{})
      end)
      |> Map.put("tenant", Ash.PlugHelpers.get_tenant(conn))
      |> Map.put("context", Ash.PlugHelpers.get_context(conn))
      |> put_session_actor(conn)
      |> then(&if scope_module, do: Map.put(&1, "scope", scope_module), else: &1)
      |> then(
        &if default_scope_subject,
          do: Map.put(&1, "default_scope", to_string(default_scope_subject)),
          else: &1
      )

    resources
    |> Stream.map(&{to_string(Info.authentication_subject_name!(&1)), &1})
    |> Enum.reduce(acc, fn {subject_name, resource}, session ->
      put_subject_session(session, conn, subject_name, resource)
    end)
  end

  @actor_salt "ash_authentication_phoenix live session actor"

  @doc false
  @spec put_session_actor(map, Plug.Conn.t()) :: map
  def put_session_actor(session, conn) do
    actor = Ash.PlugHelpers.get_actor(conn)

    if is_nil(actor) or authenticated_record?(actor) do
      session
    else
      Map.put(session, "actor", Phoenix.Token.encrypt(conn, @actor_salt, actor))
    end
  end

  @doc false
  @spec session_actor(Socket.t(), map) :: term
  def session_actor(socket, %{"actor" => token}) do
    {:ok, actor} = Phoenix.Token.decrypt(socket, @actor_salt, token, max_age: :infinity)
    actor
  end

  def session_actor(_socket, _session), do: nil

  @doc false
  @spec form_context(Socket.t(), map) :: map
  def form_context(socket, session) do
    context = session["context"] || %{}

    case session_actor(socket, session) do
      nil -> context
      actor -> Map.update(context, :private, %{actor: actor}, &Map.put(&1, :actor, actor))
    end
  end

  defp authenticated_record?(%module{}),
    do: Ash.Resource.Info.resource?(module) and AshAuthentication in Spark.extensions(module)

  defp authenticated_record?(_actor), do: false

  defp put_subject_session(session, conn, subject_name, resource) do
    case Map.fetch(conn.assigns, String.to_existing_atom("current_#{subject_name}")) do
      {:ok, user} when is_struct(user, resource) ->
        key =
          case Info.authentication_tokens_require_token_presence_for_authentication?(resource) do
            true -> "#{subject_name}_token"
            false -> to_string(subject_name)
          end

        case Plug.Conn.get_session(conn, key) do
          nil -> session
          token_or_subject -> Map.put(session, key, token_or_subject)
        end

      _ ->
        session
    end
  end

  defp assign_user(socket, current_subject_name, subject, resource, opts) do
    assign_new(socket, current_subject_name, fn ->
      case AshAuthentication.subject_to_user(
             subject,
             resource,
             opts
           ) do
        {:ok, user} -> user
        _ -> nil
      end
    end)
  end

  # shamelessly copied from AshAuthentication.Plug.Helpers
  defp split_identifier(subject, resource) do
    if Info.authentication_session_identifier!(resource) == :jti do
      case String.split(subject, ":", parts: 2) do
        [jti, subject] -> {:ok, jti, subject}
        _ -> :error
      end
    else
      {:ok, nil, subject}
    end
  end

  # An `:unsafe` session carries no JTI, so there is nothing to consult.
  defp validate_session_jti(_resource, nil, _opts), do: :ok

  defp validate_session_jti(resource, jti, opts) do
    token_resource = Info.authentication_tokens_token_resource!(resource)

    if Actions.jti_revoked?(token_resource, jti, opts) do
      :error
    else
      :ok
    end
  end
end
