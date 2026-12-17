require "test_helper"

class PlanTest < ActiveSupport::TestCase
  test "date validation messages use the plan namespace in both locales" do
    { en: [ "Target date can't be blank", "Start date must be on or before target date" ],
      ko: [ "목표 날짜를 입력하세요.", "시작 날짜는 목표 날짜보다 늦을 수 없습니다" ] }.each do |locale, messages|
      I18n.with_locale(locale) do
        plan = Plan.new(creative: creatives(:tshirt))
        assert_not plan.valid?
        assert_includes plan.errors.full_messages, messages.first
        plan.target_date = plan.start_date - 1.day
        assert_not plan.valid?
        assert_includes plan.errors.full_messages, messages.last
      end
    end
  end

  test "progress averages tagged trees" do
    user = users(:one)
    Current.session = OpenStruct.new(user: user)

    root1 = Creative.create!(user: user, description: "Root1", progress: 0)
    child1 = Creative.create!(user: user, parent: root1, description: "Child1", progress: 0.2)
    child2 = Creative.create!(user: user, parent: root1, description: "Child2", progress: 0.8)

    root2 = Creative.create!(user: user, description: "Root2", progress: 0)
    child3 = Creative.create!(user: user, parent: root2, description: "Child3", progress: 0.7)

    plan_creative = Creative.create!(user: user, description: "P", progress: 0)
    plan = Plan.create!(creative: plan_creative, target_date: Date.today, owner: user)
    Tag.create!(creative_id: child1.id, label: plan)
    Tag.create!(creative_id: child2.id, label: plan)
    Tag.create!(creative_id: child3.id, label: plan)

    assert_in_delta 0.4, plan.progress, 0.001

    Current.reset
  end
end
