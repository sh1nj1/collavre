require_relative "../application_system_test_case"

class TopicContrastTest < ApplicationSystemTestCase
  test "selected topics have readable text in both themes" do
    user = User.create!(email: "contrast@example.com", password: SystemHelpers::PASSWORD,
                        name: "Reader", email_verified_at: Time.current, notifications_enabled: false)
    creative = Creative.create!(description: "Topic contrast", user: user)
    comment = creative.comments.create!(user: user, content: "Check contrast")
    sign_in_via_ui(user)
    visit collavre.creatives_path(id: creative.id, comment_id: comment.id)
    topic = find("#comment-topics .topic-tag.active", match: :first)

    %w[light dark].each do |theme|
      page.execute_script("document.body.classList.remove('light-mode', 'dark-mode'); document.body.classList.add(arguments[0])", "#{theme}-mode")
      colors = topic.style("color", "background-color")
      low, high = colors.values.map { |color| luminance(color) }.sort
      assert_operator (high + 0.05) / (low + 0.05), :>=, 4.5, "#{theme} theme #{colors}"
    end
  end

  private

  def luminance(color)
    channels = color.scan(/\d+/).first(3).map do |value|
      channel = value.to_f / 255
      channel <= 0.04045 ? channel / 12.92 : ((channel + 0.055) / 1.055)**2.4
    end
    channels.zip([ 0.2126, 0.7152, 0.0722 ]).sum { |value, weight| value * weight }
  end
end
