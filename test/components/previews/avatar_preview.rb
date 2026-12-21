# Pair the decorative image with the user's visible name.
class AvatarPreview < ViewComponent::Preview
  layout "component_preview"

  # Use the anonymous fallback when there is no user.
  def anonymous
    render Collavre::AvatarComponent.new(user: nil)
  end

  # A user without a photo gets the first character of their display name.
  def initial
    render Collavre::AvatarComponent.new(user: Collavre::User.new(name: "Alex"), size: 24)
  end

  # Check non-Latin initials at profile size.
  def korean_initial
    render Collavre::AvatarComponent.new(user: Collavre::User.new(name: "김민지"), size: 48)
  end
end
