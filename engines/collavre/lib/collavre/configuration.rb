module Collavre
  class Configuration
    attr_accessor :user_class_name, :current_user_method, :parent_controller_name

    def initialize
      @parent_controller_name = "ApplicationController"
      @user_class_name = "User"
      @current_user_method = -> { Current.user }
    end

    # Resolve at class definition time so reloads pick up the current class.
    # The parent supplies authentication, locale and request protection.
    def parent_controller
      parent_controller_name.constantize
    end

    def user_class
      @user_class_name.constantize
    end
  end
end
