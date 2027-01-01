# SPDX-FileCopyrightText: 2022 Alembic Pty Ltd
#
# SPDX-License-Identifier: MIT

defmodule AshAuthentication.Phoenix.Components.Password.TokenHandoff do
  @moduledoc false

  use Phoenix.Component
  import AshAuthentication.Phoenix.Components.Helpers, only: [auth_path: 6]
  import Phoenix.LiveView, only: [redirect: 2]

  attr :id, :string, required: true
  attr :action, :string, required: true
  attr :params, :map, required: true

  def post_form(assigns) do
    ~H"""
    <.form
      for={%{}}
      id={@id}
      action={@action}
      method="POST"
      phx-trigger-action={@params != nil}
      class="hidden"
    >
      <input type="hidden" name="token" value={@params[:token]} />
      <input
        :if={@params[:remember_me]}
        type="hidden"
        name="remember_me"
        value={@params[:remember_me]}
      />
    </.form>
    """
  end

  def hand_off(socket, assign_key, params) do
    if sign_in_token_via_post?(socket.assigns.strategy) do
      assign(socket, assign_key, params)
    else
      redirect(socket,
        to:
          auth_path(
            socket,
            socket.assigns.subject_name,
            socket.assigns.auth_routes_prefix,
            socket.assigns.strategy,
            :sign_in_with_token,
            params
          )
      )
    end
  end

  def sign_in_token_via_post?(strategy) do
    Map.get(strategy, :sign_in_tokens_enabled?, false) &&
      Map.get(strategy, :sign_in_token_via_post?, false)
  end
end
