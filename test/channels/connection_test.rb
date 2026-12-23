require "test_helper"

class ApplicationCableConnectionTest < ActionCable::Connection::TestCase
  tests ApplicationCable::Connection

  setup { @session = users(:one).sessions.create!(last_active_at: 2.days.ago) }

  test "accepts a live session" do
    cookies.signed[:session_id] = @session.id
    connect
    assert_equal users(:one).id, connection.current_user.id
  end

  test "rejects an expired session" do
    Collavre::SystemSetting.stub(:session_timeout_enabled?, true) do
      Collavre::SystemSetting.stub(:session_timeout, 1.hour) do
        cookies.signed[:session_id] = @session.id
        assert_reject_connection { connect }
      end
    end
  end
end
