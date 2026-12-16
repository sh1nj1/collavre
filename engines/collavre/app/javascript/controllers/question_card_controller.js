import { Controller } from '@hotwired/stimulus'
import QuestionCardForm from '../modules/question_card_form'
import { buildAnswerText, insertAnswerText } from '../modules/question_card_answers'

// Answers typed into a card that was then cancelled, by comment id, so
// reopening the card continues there.
const drafts = new Map()

// The form belongs to the page, not to the message element: a message is
// re-rendered whenever it changes (read receipts, reactions), and that must
// neither close the form someone is filling in nor lose their answers.
let openForm = null

// A question card on an agent's message (comments/_question_card). Opens the
// slide form over the chat; when it is finished, the answers given so far are
// put in the chat input as quoted questions with their answers, for the user
// to rework and send as an ordinary message.
export default class extends Controller {
  static values = { card: Object, labels: Object, commentId: Number }

  open(event) {
    event.stopPropagation()
    const popup = this.element.closest('#comments-popup')
    const textarea = (popup || document).querySelector('#new-comment-form textarea')
    if (!textarea || openForm?.isOpen()) return

    openForm?.hide()
    const commentId = this.commentIdValue
    const card = this.cardValue
    const draft = drafts.get(commentId) || { index: 0, answers: {} }
    drafts.set(commentId, draft)
    openForm = new QuestionCardForm({
      card,
      labels: this.labelsValue,
      draft,
      container: popup,
      onDone: (answers) => {
        drafts.delete(commentId)
        const text = buildAnswerText(card.questions, answers)
        if (text) insertAnswerText(textarea, text)
        else textarea.focus()
      },
      onCancel: () => textarea.focus(),
    })
    openForm.show()
  }
}
