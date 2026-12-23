require "test_helper"

class StorageConfigTest < ActiveSupport::TestCase
  # Kamal passes unset variables to the container as empty strings.
  test "blank AWS variables fall back to the default region and bucket" do
    original = ENV.to_h.slice("AWS_REGION", "AWS_S3_BUCKET")
    ENV["AWS_REGION"] = ""
    ENV["AWS_S3_BUCKET"] = ""

    amazon = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/storage.yml"))["amazon"]

    assert_equal "ap-northeast-2", amazon["region"]
    assert_equal "collavre-uploads-test", amazon["bucket"]
  ensure
    %w[AWS_REGION AWS_S3_BUCKET].each { |key| ENV[key] = original[key] }
  end
end
