require_relative "../application_system_test_case"

class StopButtonThemeTest < ApplicationSystemTestCase
  test "stop labels and icons stay readable when the button and danger colors match" do
    visit collavre.landing_path
    page.execute_script(<<~JS)
      const container = document.createElement("div")
      container.style.cssText = "--surface-btn: #cc0000; --color-danger: #cc0000; --text-on-btn: #fff0e8"
      for (const name of ["comment-stop-btn", "agent-stop-btn"]) {
        const button = document.createElement("button")
        button.className = name
        button.innerHTML = '<span class="agent-stop-icon">■</span> Stop'
        container.append(button)
      }
      document.body.prepend(container)
    JS

    %w[comment-stop-btn agent-stop-btn].each do |name|
      button = find(".#{name}")
      assert_stop_colors(button)
      button.hover
      assert_stop_colors(button)
    end
  end

  private

  def assert_stop_colors(button)
    assert_equal "rgb(204, 0, 0)", button.evaluate_script("getComputedStyle(this).backgroundColor")
    [ button, button.find(".agent-stop-icon") ].each do |element|
      assert_equal "rgb(255, 240, 232)", element.evaluate_script("getComputedStyle(this).color")
    end
  end
end
