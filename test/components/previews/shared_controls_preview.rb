# Static examples of the engine styles. The host controller owns events and data.
class SharedControlsPreview < ViewComponent::Preview
  layout "component_preview"

  # Share and mention menus use the same scrollable list.
  def autocomplete
    render_with_template
  end

  # Search and modal overlays share a backdrop. Keep the panel above it.
  def overlay
    render_with_template
  end

  # Compare the chat and inbox decision buttons in both themes.
  def approval_actions
    render_with_template
  end

  # Tab between the round add action and the expanded topic list.
  def chat_actions
    render_with_template
  end

  # Apply selection on the parent option. Keep the shortcut key decorative.
  def shortcuts
    render_with_template
  end

  # Use stacked-form for spacing. Opt into full-width controls separately.
  def settings
    render_with_template
  end

  # Keep an engine-specific close ID. A read-only repository has no checkbox.
  def integration
    render_with_template
  end

  # Original, translated and partially translated with a retry action.
  def translation
    render_with_template
  end
end
