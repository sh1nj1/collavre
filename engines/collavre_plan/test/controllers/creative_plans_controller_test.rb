require "test_helper"

class CreativePlansControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(email: "plan@example.com", password: TEST_PASSWORD, name: "Planner", email_verified_at: Time.current)
    @plan_creative = Creative.create!(user: @user, description: "Launch")
    @plan = Plan.create!(creative: @plan_creative, owner: @user, target_date: Date.today)
    @creative = Creative.create!(user: @user, description: "Root")
    sign_in_as(@user)
  end

  test "the picker and tagging only use readable plans" do
    other = users(:two)
    anchor = Creative.create!(user: other, description: "Private plan")
    private_plan = Plan.create!(creative: anchor, owner: other, target_date: Date.tomorrow)

    get creatives_path(select_mode: 1)
    assert_response :success
    assert_select "#plan-id-select option[value='#{@plan.id}']", count: 1
    assert_select "#plan-id-select option[value='#{private_plan.id}']", count: 0

    params = { plan_id: private_plan.id, creative_ids: @creative.id }
    post collavre_plan_engine.creative_plan_path, params: params, as: :json
    assert_response :unprocessable_entity
    assert_not @creative.tags.exists?(label: private_plan)

    CreativeShare.create!(creative: anchor, user: @user, permission: :read)
    post collavre_plan_engine.creative_plan_path, params: params, as: :json
    assert_response :ok
    assert @creative.tags.exists?(label: private_plan)
  end

  test "tagging respects inherited write access and explicit denials" do
    other = users(:two)
    parent = Creative.create!(user: other, description: "Shared")
    child = Creative.create!(user: other, parent: parent, description: "Allowed")
    denied = Creative.create!(user: other, parent: parent, description: "Denied")
    CreativeShare.create!(creative: parent, user: @user, permission: :write)
    CreativeShare.create!(creative: denied, user: @user, permission: :no_access)

    params = { plan_id: @plan.id, creative_ids: "#{child.id},#{denied.id}" }
    post collavre_plan_engine.creative_plan_path, params: params, as: :json
    assert_response :ok
    assert child.tags.exists?(label: @plan)
    assert_not denied.tags.exists?(label: @plan)
  end

  test "applies plan tags to creatives via HTML" do
    post collavre_plan_engine.creative_plan_path, params: { plan_id: @plan.id, creative_ids: @creative.id }

    assert_redirected_to creatives_path(select_mode: 1)
    assert_equal 1, @creative.tags.where(label: @plan).count
    assert_equal I18n.t("collavre.creatives.index.plan_tags_applied", default: "Plan tags applied to selected creatives."), flash[:notice]
  end

  test "applies plan tags to creatives via JSON" do
    post collavre_plan_engine.creative_plan_path, params: { plan_id: @plan.id, creative_ids: @creative.id }, as: :json

    assert_response :ok
    json_response = JSON.parse(response.body)
    assert_equal I18n.t("collavre.creatives.index.plan_tags_applied", default: "Plan tags applied to selected creatives."), json_response["message"]
    assert_equal 1, @creative.tags.where(label: @plan).count
  end

  test "removes plan tags from creatives via HTML" do
    @creative.tags.create!(label: @plan)

    delete collavre_plan_engine.creative_plan_path, params: { plan_id: @plan.id, creative_ids: @creative.id }

    assert_redirected_to creatives_path(select_mode: 1)
    assert_not @creative.tags.exists?(label: @plan)
    assert_equal I18n.t("collavre.creatives.index.plan_tags_removed", default: "Plan tag removed from selected creatives."), flash[:notice]
  end

  test "removes plan tags from creatives via JSON" do
    @creative.tags.create!(label: @plan)

    delete collavre_plan_engine.creative_plan_path, params: { plan_id: @plan.id, creative_ids: @creative.id }, as: :json

    assert_response :ok
    json_response = JSON.parse(response.body)
    assert_equal I18n.t("collavre.creatives.index.plan_tags_removed", default: "Plan tag removed from selected creatives."), json_response["message"]
    assert_not @creative.tags.exists?(label: @plan)
  end

  test "returns alert when parameters are missing via HTML" do
    post collavre_plan_engine.creative_plan_path, params: { plan_id: nil, creative_ids: "" }

    assert_redirected_to creatives_path(select_mode: 1)
    assert_equal I18n.t("collavre.creatives.index.plan_tag_failed", default: "Please select a plan and at least one creative."), flash[:alert]
  end

  test "returns error when parameters are missing via JSON" do
    post collavre_plan_engine.creative_plan_path, params: { plan_id: nil, creative_ids: "" }, as: :json

    assert_response :unprocessable_entity
    json_response = JSON.parse(response.body)
    assert_equal I18n.t("collavre.creatives.index.plan_tag_failed", default: "Please select a plan and at least one creative."), json_response["error"]
  end
end
