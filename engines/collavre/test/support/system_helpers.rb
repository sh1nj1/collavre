module SystemHelpers
  PASSWORD = "P4ssW0rd!2"

  def collavre
    Collavre::Engine.routes.url_helpers
  end

  def main_app
    Rails.application.routes.url_helpers
  end

  def sign_in_via_ui(user, password: PASSWORD)
    visit collavre.new_session_path
    fill_in placeholder: I18n.t("collavre.users.new.enter_your_email"), with: user.email
    fill_in placeholder: I18n.t("collavre.users.new.enter_your_password"), with: password
    find("#sign-in-submit").click
    assert_current_path post_sign_in_path, ignore_query: true
  end

  # Mirrors Collavre::ApplicationController#redirect_authenticated_root_to_home:
  # authenticated users hitting "/" are redirected to home_page_path_authenticated
  # unless it is blank or "/", in which case they stay at root.
  def post_sign_in_path
    target = Collavre::SystemSetting.home_page_path_authenticated
    return root_path if target.blank? || target == "/"
    target
  end

  # The notice bar drops in shortly after page load and pushes the page down,
  # so a click whose coordinates Selenium computed earlier can land on the
  # element above the intended one. Every visit therefore waits for the bar
  # to settle before the test goes on to click anything.
  def visit(...)
    super
    wait_for_notice_bar
  end

  # Polled from Ruby rather than awaited in an async script: a tab that is not
  # being painted never finishes its animations, and the drag helpers shorten
  # the driver's script timeout for the rest of the session. When the bar has
  # not settled within the wait time the test simply carries on.
  def wait_for_notice_bar
    page.execute_script(<<~JS)
      const bar = document.querySelector('[data-controller~="notice-bar"]');
      const controller = bar && window.Stimulus?.getControllerForElementAndIdentifier(bar, 'notice-bar');
      window.__noticeBarSettled = false;
      Promise.resolve(controller?.work)
        .then(() => Promise.allSettled(controller?.stackTarget.getAnimations().map(a => a.finished) || []))
        .then(() => { window.__noticeBarSettled = true; });
    JS
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + Capybara.default_max_wait_time
    until page.evaluate_script("window.__noticeBarSettled === true")
      break if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.05
    end
  end

  def resize_window_to(width = 1200, height = 800)
    page.current_window.resize_to(width, height)
  rescue Capybara::NotSupportedByDriverError
    # Ignore for drivers that do not support resizing.
  end

  def assert_docked_comments_loaded
    assert_selector "#comments-popup", wait: 10 do |popup|
      page.evaluate_script(<<~JS, popup)
        ((element) => {
          const controller = window.Stimulus?.getControllerForElementAndIdentifier(
            element,
            'comments--list'
          );
          return controller?.initialLoadComplete === true;
        })(arguments[0])
      JS
    end
    # Opening chat can schedule composer focus and scrolling after list loading.
    # Let that render finish before a test moves focus or opens a lazy frame.
    page.evaluate_async_script(<<~JS)
      const done = arguments[0];
      requestAnimationFrame(() => requestAnimationFrame(() => done()));
    JS
  end

  def wait_for_network_idle(timeout: Capybara.default_max_wait_time)
    start = Time.now
    while Time.now - start < timeout
      active = page.evaluate_script(<<~JS)
      window.__pendingXHRs = window.__pendingXHRs || 0;
      (function(){
        if (!window.__networkHooked) {
          const origOpen = XMLHttpRequest.prototype.open;
          XMLHttpRequest.prototype.open = function() {
            window.__pendingXHRs++;
            this.addEventListener('loadend', () => window.__pendingXHRs--);
            origOpen.apply(this, arguments);
          };
          window.__networkHooked = true;
        }
      })();
      window.__pendingXHRs
    JS

      break if active == 0
      sleep 0.05
    end
  end
end
