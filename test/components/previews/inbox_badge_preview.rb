# Give each live badge a unique ID and label the parent inbox control.
class InboxBadgePreview < ViewComponent::Preview
  layout "component_preview"

  # Use an explicit unread count when the caller has already computed it.
  def unread
    render Collavre::Inbox::BadgeComponent.new(count: 12)
  end

  # Preserve the hidden target for future updates. An empty canvas is expected.
  def hidden
    render Collavre::Inbox::BadgeComponent.new(count: 0)
  end

  # Show a dot without a numeral when comments exist but all have been read.
  def read
    render Collavre::Inbox::BadgeComponent.new(count: 0, show_zero: true)
  end
end
