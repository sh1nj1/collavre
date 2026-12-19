module Collavre
  class CreativeVisitTracker
    def initialize(user, session, headers)
      @user = user
      @session = session
      @headers = headers
    end

    def remember(creative, client_id:, sequence:, received_at:)
      return unless @user && creative

      @user.with_lock do
        same_client = @user.last_visited_creative_client_id == client_id
        sequence ||= issue_sequence_locked
        return sequence if same_client && @user.last_visited_creative_visit_sequence.to_i >= sequence
        return sequence if !same_client && @user.last_visited_creative_at &&
          @user.last_visited_creative_at >= received_at

        @user.update_columns(
          last_visited_creative_id: creative.id,
          # A request can wait on this lock after it reaches Rails. Retain
          # its arrival time so an older request from another browser session
          # cannot overwrite a Creative recorded by a later-arriving visit.
          last_visited_creative_at: received_at,
          last_visited_creative_client_id: client_id,
          last_visited_creative_visit_sequence: sequence
        )
        sequence
      end
    end

    def issue_sequence
      @user.with_lock { issue_sequence_locked }
    end

    def issue_sequence_locked
      sequence = [
        @user.last_visited_creative_issued_sequence.to_i,
        @user.last_visited_creative_visit_sequence.to_i
      ].max + 1
      @user.update_column(:last_visited_creative_issued_sequence, sequence)
      sequence
    end

    private :issue_sequence_locked

    def client_id
      @session[:last_visited_creative_client_id] ||= SecureRandom.uuid
    end

    def sequence_from_header
      supplied_sequence = @headers["X-Collavre-Last-Visited-Creative-Sequence"].to_i
      supplied_sequence if supplied_sequence.positive? && visit_token_client_id == client_id
    end

    def token_for(creative, client_id, sequence)
      return unless creative && client_id && sequence

      Rails.application.message_verifier(:last_visited_creative).generate({
        "creative_id" => creative.id,
        "client_id" => client_id,
        "sequence" => sequence
      })
    end

    def restore(creative, token)
      visit = Rails.application.message_verifier(:last_visited_creative).verified(token)
      sequence = @headers["X-Collavre-Last-Visited-Creative-Sequence"].to_i
      return unless visit.is_a?(Hash) && visit["creative_id"] == creative.id &&
        visit["client_id"] == client_id

      { client_id: visit.fetch("client_id"), sequence: sequence.positive? ? sequence : nil }
    rescue ActiveSupport::MessageVerifier::InvalidSignature, KeyError, ArgumentError
      nil
    end

    private

    def visit_token_client_id
      token = @headers["X-Collavre-Last-Visited-Creative-Token"]
      visit = Rails.application.message_verifier(:last_visited_creative).verified(token)
      visit["client_id"] if visit.is_a?(Hash)
    rescue ActiveSupport::MessageVerifier::InvalidSignature
      nil
    end
  end
end
