require "test_helper"

class EncryptionMaintenanceTest < ActiveSupport::TestCase
  setup { @user = User.create!(email: "enc@example.com", name: "Enc", password: TEST_PASSWORD, llm_api_key: "secret") }

  test "covers encrypted models from every engine" do
    names = EncryptionMaintenance.models.map(&:name)

    %w[
      Collavre::User Collavre::AgentGateway Collavre::AgentWorkspace Collavre::IntegrationSetting
      CollavreGithub::Account CollavreGithub::RepositoryLink CollavreSlack::SlackAccount
    ].each { |name| assert_includes names, name }
  end

  test "re-encrypts readable values" do
    before = @user.ciphertext_for(:llm_api_key)

    assert_empty EncryptionMaintenance.reencrypt(@user)

    @user.reload
    assert_equal "secret", @user.llm_api_key
    assert_not_equal before, @user.ciphertext_for(:llm_api_key)
  end

  test "keeps ciphertext it cannot decrypt" do
    foreign = foreign_ciphertext
    store(foreign)
    record = Collavre::User.find(@user.id)

    assert_equal [ :llm_api_key ], EncryptionMaintenance.reencrypt(record).map(&:to_sym)
    assert_equal foreign, stored
  end

  test "reports readable counts and unreadable records" do
    store(foreign_ciphertext)

    readable, errors = EncryptionMaintenance.each_result(models: [ Collavre::User ]) do |record|
      EncryptionMaintenance.unreadable_attributes(record)
    end

    assert_equal Collavre::User.unscoped.count - 1, readable
    assert_equal [ "Collavre::User##{@user.id}: cannot decrypt llm_api_key" ], errors
  end

  test "reports a record that raises and continues" do
    readable, errors = EncryptionMaintenance.each_result(models: [ Collavre::User ]) do |record|
      raise "boom" if record.id == @user.id
      []
    end

    assert_equal Collavre::User.unscoped.count - 1, readable
    assert_equal [ "Collavre::User##{@user.id}: RuntimeError: boom" ], errors
  end

  private

  def foreign_ciphertext
    provider = ActiveRecord::Encryption::DerivedSecretKeyProvider.new("another-key")
    ActiveRecord::Encryption::Encryptor.new.encrypt("secret", key_provider: provider)
  end

  def store(ciphertext)
    connection = Collavre::User.connection
    connection.execute("UPDATE users SET llm_api_key = #{connection.quote(ciphertext)} WHERE id = #{@user.id}")
  end

  def stored
    Collavre::User.connection.select_value("SELECT llm_api_key FROM users WHERE id = #{@user.id}")
  end
end
