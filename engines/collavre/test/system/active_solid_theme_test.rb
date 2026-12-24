require_relative "../application_system_test_case"

class ActiveSolidThemeTest < ApplicationSystemTestCase
  test "selected topics, drop targets and primary buttons follow the theme with readable white text" do
    visit collavre.landing_path
    light = backgrounds("light-mode")
    dark = backgrounds("dark-mode")
    assert_not_equal light, dark
    green = backgrounds("light-mode", "rgba(0, 255, 0, 0.5)")
    assert_equal [ 0, 0, 255 ], green.values_at(0, 2, 3)
    assert_operator green[1], :>, 0
    assert_equal [ 18, 52, 86, 255 ], backgrounds("dark-mode", "#123456")
    assert_equal [ 80, 0, 0, 255 ], backgrounds("light-mode", "lime", "#500000")
  end

  private

  def backgrounds(mode, active = "", solid = "")
    colors = page.evaluate_script(<<~JS, mode, active, solid)
      ((mode, active, solid) => {
        const body = document.body
        body.classList.remove("dark-mode", "light-mode")
        body.classList.add(mode)
        body.style.setProperty("--color-active", active)
        body.style.setProperty("--color-active-solid", solid)
        // Normalize computed colors from any CSS color space to sRGB bytes.
        const ctx = document.createElement("canvas").getContext("2d")
        return ["topic-tag active", "topic-tag dnd-over-into", "landing-btn"].map(classes => {
          const el = document.createElement("span")
          el.className = classes
          body.append(el)
          ctx.clearRect(0, 0, 1, 1)
          ctx.fillStyle = getComputedStyle(el).backgroundColor
          ctx.fillRect(0, 0, 1, 1)
          el.remove()
          return Array.from(ctx.getImageData(0, 0, 1, 1).data)
        })
      })(arguments[0], arguments[1], arguments[2])
    JS
    assert_equal 1, colors.uniq.size, colors.inspect
    rgb = colors.first
    assert_equal 255, rgb.last
    channels = rgb.first(3).map do |byte|
      c = [ byte * 1.1 / 255, 1 ].min
      c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055)**2.4
    end
    luminance = channels.zip([ 0.2126, 0.7152, 0.0722 ]).sum { |c, weight| c * weight }
    assert_operator 1.05 / (luminance + 0.05), :>=, 4.5
    rgb
  end
end
