# SPDX-FileCopyrightText: 2022 Alembic Pty Ltd
#
# SPDX-License-Identifier: MIT

defmodule AshAuthentication.Phoenix.Components.Password.TokenHandoff do
  @moduledoc false

  use Phoenix.Component

  def hand_off(socket, assign_key, params) do
    assign(socket, assign_key, params)
  end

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
end
