# frozen_string_literal: true

module Collavre
  class InlineAgentLoginsController < ApplicationController
    include Collavre::ProxyErrorResponse
    include Collavre::CustomBaseUrlValidation
    before_action :set_login
    before_action :require_manager, except: :show
    before_action :require_mutable_session, only: [ :create_session, :show_session, :submit, :cancel ]
    before_action :check_session, only: [ :show_session, :submit, :cancel ]
    rescue_from CliProxy::Client::Error, with: :render_proxy_error

    def show
      render :show, layout: false
    end

    def status
      return render_provider_status if @login.direct?

      engine = @login.client.engines.fetch("data", []).find { |row| row["engine"] == @login.engine }
      engine = engine.merge("flows" => Array(engine["flows"]).presence || [ engine["flow"] ]) if engine
      snapshot = @login.session_snapshot
      render json: { engines: Array.wrap(engine), session: snapshot, resumed: @login.data["resumed"], authorized: @login.data["authorized"] }
    end

    def provider
      @login.check_session_mutable!
      return head :conflict if @login.data["authorized"]

      fields = params.permit(:model, :auth_secret, :base_url)
      base_url = fields[:base_url].to_s.strip.presence
      validate_custom_gateway_base_url!(base_url, allow_private: @login.agent.private_endpoint_allowed?) if base_url
      attributes = ProviderLogin.new(@login.agent).verified_attributes(
        model: fields[:model], secret: fields[:auth_secret], base_url: base_url)
      return render_connection_error unless attributes

      @login.save_provider!(attributes)
      render json: { status: "authorized", engine: @login.engine }
    rescue ActiveRecord::RecordInvalid
      render_connection_error
    end

    def create_session
      attempt = @login.begin_session!
      response = @login.client.create_auth_session(@login.engine, flow: params[:flow].presence,
        provisioning_url: "#{request.base_url}#{agent_provision_manifest_path(agent_id: @login.agent.id, token: @login.workspace.manifest_token)}")
      @login.remember_session!(response, attempt: attempt)
      render json: response, status: :created
    end

    def show_session
      render json: @login.observe_session!(@login.client.auth_session(@login.engine, params[:session_id]), params[:session_id])
    end

    def submit
      base_url = params[:base_url].presence
      validate_custom_gateway_base_url!(base_url) if base_url
      response = @login.client.submit_auth_session(@login.engine, params[:session_id], params[:auth_secret], base_url: base_url)
      render json: @login.observe_session!(response, params[:session_id])
    end

    def cancel
      # Revoke locally before I/O so an in-flight poll cannot authorize a replay.
      @login.observe_session!({ "status" => "cancelled" }, params[:session_id])
      render json: @login.client.cancel_auth_session(@login.engine, params[:session_id])
    end

    def resume
      @login.resume!
      render json: { resumed: true }
    end

    private

    def render_provider_status
      authorized = @login.data["authorized"]
      session = ProviderLogin.new(@login.agent).session unless authorized
      render json: { session: session, authorized: authorized, resumed: @login.data["resumed"] }
    end

    def render_connection_error
      render json: { error: { message: t("collavre.inline_agent_login.connection_failed") } }, status: :unprocessable_entity
    end

    def set_login
      response.headers["Cache-Control"] = "private, no-store"
      @comment = Comment.visible_to(Current.user).find(params[:comment_id])
      @login = CliProxy::InlineLogin.new(@comment, Current.user)
      return if action_name == "show" && @login.settled_card_visible?

      return head :not_found unless @login.accessible?
      return if %w[show status resume].include?(action_name)

      head :not_found unless @login.direct? == (action_name == "provider")
    end

    def require_manager
      head :forbidden unless @login.manageable?
    end

    def require_mutable_session
      @login.check_session_mutable!
    end

    def check_session
      @login.check_session!(params[:session_id])
    end
  end
end
