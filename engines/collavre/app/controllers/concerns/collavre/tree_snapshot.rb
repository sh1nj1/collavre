# frozen_string_literal: true

module Collavre
  module TreeSnapshot
    private

    # Always build the authorized representation before accepting a snapshot.
    # The browser persists ciphertext only. A changed representation or user
    # receives a different key, so old snapshots cannot be opened on a hit.
    def render_tree_snapshot(payload)
      version = request.headers["X-Tree-Snapshot"]
      return render json: payload unless Current.user && version.present?

      json = payload.to_json
      digest = Digest::SHA256.hexdigest(json)
      scope = "creative-tree-v1/#{Current.user.id}/#{digest}"
      key = OpenSSL::HMAC.digest("SHA256", Rails.application.secret_key_base, scope)
      tag = Digest::SHA256.hexdigest(key)
      no_store
      response.set_header("X-Tree-Version", tag)
      response.set_header("X-Tree-Key", Base64.strict_encode64(key))
      response.set_header("X-Tree-Digest", digest)
      return head :no_content if version == tag

      render json: json
    end
  end
end
