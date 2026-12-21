require "test_helper"

class IntegrationModalTest < ActionView::TestCase
  %i[github slack].each do |provider|
    test "#{provider} keeps its close hook and names the button in each locale" do
      %i[en ko].each do |locale|
        I18n.with_locale(locale) do
          html = render partial: "collavre_#{provider}/integrations/modal",
                        locals: { integration: Collavre::IntegrationRegistry.find(provider) }
          buttons = Nokogiri::HTML.fragment(html).css("button#close-#{provider}-modal[type=button]")
          assert_equal 1, buttons.size
          assert_equal I18n.t!("collavre.comments.close"), buttons.first["aria-label"]
        end
      end
    end
  end
end
