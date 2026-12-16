# frozen_string_literal: true

require "test_helper"

module Collavre
  module ChangeRequests
    class ProviderTest < ActiveSupport::TestCase
      class Bare < Provider
        def key
          :bare
        end
      end

      setup do
        # Engines register their own providers; start from none so this test
        # only sees the ones it adds.
        @registered = Registry.instance_variable_get(:@providers)
        Registry.instance_variable_set(:@providers, {})
      end

      teardown do
        Registry.instance_variable_set(:@providers, @registered)
      end

      test "an operation a provider leaves alone is unsupported" do
        error = assert_raises(Provider::Unsupported) { Bare.new.merge(topic: nil, ref: nil) }
        assert_equal "The bare provider does not support pr_merge.", error.message
        I18n.with_locale(:ko) do
          assert_equal "bare 제공자는 pr_merge을(를) 지원하지 않습니다.", Bare.new.unsupported_message(:merge)
        end
      end

      test "a provider claims no URL or repository by default and must name itself" do
        assert_nil Bare.new.ref_for("https://example.com/pr/1")
        assert_not Bare.new.handles_repository?(nil, "widgets")
        assert_raises(NotImplementedError) { Provider.new.key }
      end

      test "the registry asks registered providers before the local one" do
        claiming = Class.new(Bare) do
          def ref_for(url)
            Provider::Ref.new(repository: "r", number: 1, url: url) if url.include?("bare.test")
          end

          def handles_repository?(_topic, repository)
            repository == "claimed"
          end
        end.new
        Registry.register(claiming)

        assert_equal claiming, Registry.for_url(" https://bare.test/1 ").first
        assert_equal claiming, Registry.for_repository(nil, "claimed")
        assert_equal :local, Registry.for_repository(nil, "anything-else").key
        assert_equal :local, Registry.for_url("/change_requests/7").first.key
        assert_equal 7, Registry.for_url("/change_requests/7").last.number
      end

      test "the tools report an unsupported operation as an error result" do
        user = users(:one)
        topic = Collavre::Topic.create!(name: "T", creative: creatives(:tshirt), user: user)
        Registry.register(Class.new(Bare) { def handles_repository?(*) = true }.new)
        Collavre::Current.user = user

        result = Collavre::Tools::PrCreateService.new.call(
          topic_id: topic.id, repository: "widgets", base: "main", head: "feat", title: "T"
        )
        assert_equal({ ok: false, error: "The bare provider does not support pr_create." }, result)
      ensure
        Collavre::Current.user = nil
      end
    end
  end
end
