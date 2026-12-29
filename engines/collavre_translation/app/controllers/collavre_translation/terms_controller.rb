module CollavreTranslation
  class TermsController < Collavre::ApplicationController
    before_action :require_system_admin!

    def index
      @terms = Term.order(:ko)
    end

    def create
      save_term(Term.new)
    end

    def update
      save_term(Term.find(params[:id]))
    end

    def destroy
      Term.find(params[:id]).destroy!
      redirect_to collavre_translation.terms_path, status: :see_other
    end

    private

    def save_term(term)
      term.update!(params.require(:term).permit(:ko, :en))
      redirect_to collavre_translation.terms_path, status: :see_other
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique
      @invalid_term = term
      index
      render :index, status: :unprocessable_entity
    end
  end
end
