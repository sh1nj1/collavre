require "test_helper"

class SharedUiTest < ActionView::TestCase
  %i[en ko].each do |locale|
    test "permission options preserve order and selection in #{locale}" do
      I18n.with_locale(locale) do
        render Collavre::PermissionOptionsComponent.new(selected: "feedback")
        assert_equal %w[admin write feedback read no_access], css_select("option").map { |item| item["value"] }
        assert_select "option[selected]", count: 1, text: I18n.t!("collavre.contacts.org_chart.permissions.feedback")
      end
    end
  end

  test "history retries target the shared detail controller" do
    render partial: "collavre/creative_change_sets/detail_status"
    assert_select "[data-creative-history-detail-target=content][aria-live=polite]"
    assert_select "[data-creative-history-detail-target=loading][hidden]"
    assert_select "[role=alert][hidden] button[data-action='creative-history-detail#load']"
  end

  test "form errors are escaped and announced with the supplied heading" do
    errors = ActiveModel::Errors.new(Object.new)
    errors.add(:base, "<script>example</script>")
    render partial: "collavre/shared/form_errors", locals: { errors: errors, title: "Invalid" }
    assert_select "[role=alert] strong", "Invalid"
    assert_select "[role=alert] li", "<script>example</script>"
    assert_select "script", count: 0
  end
end
