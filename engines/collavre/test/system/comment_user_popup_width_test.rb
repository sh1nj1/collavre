require_relative "../application_system_test_case"

class CommentUserPopupWidthTest < ApplicationSystemTestCase
  setup do
    @user = User.create!(
      email: "popup-width@example.com",
      password: SystemHelpers::PASSWORD,
      name: "PopupWidthUser",
      email_verified_at: Time.current,
      notifications_enabled: false
    )
    @creative = Creative.create!(description: "Root", user: @user)

    resize_window_to
    sign_in_via_ui(@user)
  end

  test "avatar model and effort editor fits the responsive profile popup" do
    agent = users(:ai_bot)
    gateway = Collavre::AgentGateway.create!(owner: @user, name: "Popup layout",
      runtime_reported_at: Time.current, runtime_manifest: { "subscriptionUsage" => {
        "collectedAt" => Time.current.iso8601,
        "codex" => { "fiveHour" => { "remaining" => 82 }, "weekly" => { "remaining" => 59 } }
      } },
      base_url: "https://proxy.example.com", admin_key: "admin", completion_key: "completion")
    agent.update!(created_by_id: @user.id, llm_vendor: "cli_proxy", agent_gateway: gateway,
      llm_model: "paperclip/codex_local/a-very-long-model-name-for-layout", reasoning_effort: "high")
    comment = @creative.comments.create!(user: agent, topic_id: @creative.main_topic.id, content: "Hello", skip_dispatch: true)

    [ [ 1200, 0 ], [ 360, 0 ], [ 1200, 400 ], [ 360, 400 ] ].each do |width, editor_delay|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
        width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      visit collavre.creative_path(@creative, open_comments: true)
      # The first WebDriver click focuses the browser. handleWindowFocus reloads
      # comments, replacing avatar menus, so focus chat before opening a menu.
      find('#comments-popup [data-comments--popup-target="title"]').click
      assert_docked_comments_loaded
      selector = "#comment_#{comment.id} .comment-user-popup"
      page.execute_script(<<~JS, editor_delay, comment.id)
        const delay = arguments[0];
        const trigger = document.querySelector(`#comment_${arguments[1]} .comment-user-menu-trigger`);
        const container = trigger.closest('[data-comment-agent-model-url-value]');
        const editorUrl = new URL(container.dataset.commentAgentModelUrlValue, location.href).href;
        const originalFetch = window.fetch;
        window.restoreAvatarFetch = () => { window.fetch = originalFetch };
        window.avatarPopupClicks = 0;
        window.avatarEditorRequests = 0;
        trigger.addEventListener('click', () => window.avatarPopupClicks++);
        window.fetch = async function(input, options) {
          const url = new URL(typeof input === 'string' ? input : input.url, location.href).href;
          if (url === editorUrl) {
            window.avatarEditorRequests++;
            await new Promise(resolve => setTimeout(resolve, delay));
          }
          return originalFetch.call(this, input, options);
        };
      JS
      find("#comment_#{comment.id} .comment-user-menu-trigger").click
      within(selector) do
        assert_selector "input[name='user[llm_model]']"
        assert_selector "select[name='user[reasoning_effort]']"
      end
      page.execute_script("window.restoreAvatarFetch()")
      assert_equal 1, page.evaluate_script("window.avatarPopupClicks")
      assert_equal 1, page.evaluate_script("window.avatarEditorRequests")
      dimensions = page.evaluate_script(<<~JS, selector)
        ((selector) => {
          const menu = document.querySelector(selector);
          const editor = menu.querySelector('.comment-agent-model-editor');
          const form = editor.querySelector('form').getBoundingClientRect();
          const model = editor.querySelector('input[type="text"]').getBoundingClientRect();
          const label = editor.querySelector('label[for^="agent-thinking-"]').getBoundingClientRect();
          const effort = editor.querySelector('select').getBoundingClientRect();
          const save = editor.querySelector('input[type="submit"]').getBoundingClientRect();
          const title = editor.querySelector('h4').getBoundingClientRect();
          const periods = editor.querySelectorAll('.subscription-period');
          const header = menu.querySelector(".comment-user-popup-header").getBoundingClientRect();
          const top = menu.getBoundingClientRect().top + menu.clientTop;
          return { titleGap: title.top - editor.getBoundingClientRect().top - editor.clientTop,
            topPadding: header.top - top, bottomPadding: top + menu.clientHeight - save.bottom,
            modelLabelGap: model.top - editor.querySelector("label").getBoundingClientRect().bottom,
            usageBarHeights: Array.from(editor.querySelectorAll('progress'), bar => bar.getBoundingClientRect().height),
            usageGap: form.top - periods[1].getBoundingClientRect().bottom,
            periodGap: periods[1].getBoundingClientRect().top - periods[0].getBoundingClientRect().bottom,
            labelGap: effort.top - label.bottom,
            modelGap: label.top - model.bottom, saveGap: save.top - effort.bottom,
            width: menu.getBoundingClientRect().width,
            scrollWidth: menu.scrollWidth, clientWidth: menu.clientWidth,
            fields: Array.from(editor.querySelectorAll('input[type="text"], select')).map(field => {
              const rect = field.getBoundingClientRect();
              return { left: rect.left, right: rect.right, formLeft: form.left, formRight: form.right };
            }) };
        })(arguments[0])
      JS
      assert_in_delta [ 360, width * 0.92 ].min, dimensions["width"], 1
      assert_equal dimensions["clientWidth"], dimensions["scrollWidth"]
      %w[topPadding bottomPadding].each { |key| assert_in_delta 16, dimensions[key], 0.5 }
      %w[titleGap modelLabelGap usageGap periodGap modelGap labelGap].each { |gap| assert_in_delta 8, dimensions[gap], 0.5 }
      assert_in_delta 12, dimensions["saveGap"], 0.5
      assert_equal [ 6, 6 ], dimensions["usageBarHeights"]
      dimensions["fields"].each do |field|
        assert_in_delta field["formLeft"], field["left"], 1
        assert_in_delta field["formRight"], field["right"], 1
      end
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end
