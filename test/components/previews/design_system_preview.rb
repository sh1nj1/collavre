class DesignSystemPreview < ViewComponent::Preview
  layout "component_preview"

  # Switch the display theme to inspect the same roles in light and dark mode.
  # @param language select [ko, en]
  def colors(language: "ko")
    render_with_template locals: { language: language == "ko" ? :ko : :en }
  end
end
