import { draftAction } from './submitted_draft_policy'
import chatDrafts from '../../lib/chat_drafts'
import { creativeQuoteTarget } from '../../lib/creative_quote'
import { borrowsComposer, settleAttentionReply } from './attention_reply'

// Take the snapshot after rewriting review text. Keep the original text
// alongside the mutable draft record, whose key may migrate during the send.
export function prepareSubmission(form, store, hasQuotes) {
  // Cancel any pending input debounce before capturing the submission. A
  // write while the request is in flight looks like a newer draft and can
  // restore the already-sent text on success. Failures persist below.
  if (form._drafts._draftSaveTimer) {
    clearTimeout(form._drafts._draftSaveTimer)
    form._drafts._draftSaveTimer = null
  }

  // Build final content from review quotes + user text
  if (hasQuotes) {
    store.backup(form.textareaTarget.value)
    form._pendingCreativeQuote = { ...creativeQuoteTarget(store.creativeQuotes), quotes: [...store.quotes] }
    form.textareaTarget.value = store.buildContent(form.textareaTarget.value)
    form._pendingReviewType = 'review'
  }

  return captureDraft(form)
}

function changedSinceObservation(drafts, key, snapshot) {
  if (!drafts._observedDrafts?.has(key)) return false
  const revision = drafts._observedStoredDraftRevisions?.get(key) || null
  return drafts._observedDrafts.get(key) !== snapshot.text || revision !== snapshot.revision
}

function captureDraft(form) {
  const submittedText = form.textareaTarget.value
  const initialSubmittedDraftKey = form._drafts._activeDraftKey
  const submittedDraftNamespace = chatDrafts.namespace()
  const initialSubmittedDraftRevisionKey =
    `${submittedDraftNamespace}:${initialSubmittedDraftKey}`
  const initialSubmittedDraft = chatDrafts.snapshot(initialSubmittedDraftKey)
  const submittedHadStash = form._stashedDraftBelongsToCurrentCreative()
  const submittedBackup = chatDrafts.latestSubmissionBackup(initialSubmittedDraftKey)
  const submittedBackupUpdatedAt = Math.max(
    Date.now(),
    (initialSubmittedDraft.updatedAt || 0) + 1,
  )
  const submittedStoredDraftChangedOutsideController = changedSinceObservation(
    form._drafts, initialSubmittedDraftRevisionKey, initialSubmittedDraft
  )
  const submittedDraft = {
    key: initialSubmittedDraftKey,
    namespace: submittedDraftNamespace,
    revisionKey: initialSubmittedDraftRevisionKey,
    storedChangedOutsideController: submittedStoredDraftChangedOutsideController,
    keyRevision: form._drafts._draftRevisions?.get(initialSubmittedDraftRevisionKey) || 0,
    storedRevision: initialSubmittedDraft.revision,
    storedUpdatedAt: initialSubmittedDraft.updatedAt,
    backupUpdatedAt: submittedBackupUpdatedAt,
    text: submittedText,
    hadStash: submittedHadStash,
    backupKey: submittedBackup?.text === submittedText ? submittedBackup.key : null,
    migratedSources: [],
  }
  form._drafts._pendingDraftSubmissions ||= new Set()
  form._drafts._pendingDraftSubmissions.add(submittedDraft)
  const submittedEditingId = form.editingId
  // Also true for a command sent while slide quotes are set aside
  // (review_quote_suspension), so it leaves the ordinary saved draft alone.
  // (nor does it for an answer to a Needs attention row).
  const submittedHadReview = borrowsComposer(form)
  submittedDraft.editing = Boolean(submittedEditingId)
  submittedDraft.hadReview = submittedHadReview
  if (submittedHadStash) {
    form._drafts._stashedDraft.submittedText = submittedText
  }
  return { submittedDraft, submittedEditingId, submittedText, submittedHadReview }
}

// Read the latest revisions before resetting the form. The user may have
// switched chats, edited the current input or saved a draft in another tab.
function readDraftState(form, { submittedDraft: draft, submittedEditingId, submittedHadReview }) {
  const active = form._drafts._activeDraftKey
  const comparable = Boolean(draft.key && active)
  const sameChat = comparable && String(draft.key) === String(active)
  const localChange = (form._drafts._draftRevisions?.get(draft.revisionKey) || 0) !== draft.keyRevision
  const action = draftAction({
    editing: Boolean(submittedEditingId),
    borrowed: submittedHadReview,
    stashed: draft.hadStash,
    hasKey: Boolean(draft.key),
    sameChat,
    localChange,
    storageChange: storageChanged(draft, submittedEditingId, submittedHadReview, localChange),
  })
  let newerDraft = null
  if (action === 'keep') {
    newerDraft = form._drafts._draftSaveSuspendedForPermission
      ? chatDrafts.get(draft.key)
      : form.textareaTarget.value
  }
  return { action, newerDraft, switchedChats: comparable && !sameChat }
}

function storageChanged(draft, editingId, borrowed, localChange) {
  if (editingId || borrowed || !draft.key || localChange) return false
  return draft.storedChangedOutsideController || chatDrafts.revision(draft.key) !== draft.storedRevision
}

function restoreAfterSend(form, { submittedDraft, submittedHadReview }, { action, newerDraft, switchedChats }) {
  const { key, namespace } = submittedDraft
  if (action === 'restore') {
    form._restoreDraft()
  } else if (action === 'keep') {
    form.textareaTarget.value = newerDraft
    form._autoResize()
    form._updateSubmitButton()
    chatDrafts.set(key, newerDraft)
    form._observeDraft(key, newerDraft, { namespace })
  } else if (action === 'clear') {
    chatDrafts.clear(key)
    form._observeDraft(key, null, { namespace })
  }
  if (!submittedHadReview) {
    form._clearMigratedSubmittedSources(submittedDraft)
    if (switchedChats) form._restoreDraft()
  }
}

function displayNewComment(form, html) {
  const list = form.listController
  if (!list) return
  // Appending in history mode would leave a gap between pages.
  if (!list.allNewerLoaded) {
    list.resetToLatest()
    return
  }
  form.renderCommentHtml(html, { replaceExisting: false })
  list.scrollToBottom()
  list.updateStickiness()
  list.markCommentsRead()
}

export function applySubmission(form, submission, reply, html) {
  const { submittedDraft, submittedEditingId, submittedText } = submission
  form._drafts.clearSubmittedBackup(submittedDraft, reply)
  if (submittedDraft.invalidated || submittedDraft.namespace !== chatDrafts.namespace()) return
  if (reply) return settleAttentionReply(form, reply, html, submittedText)

  const state = readDraftState(form, submission)
  if (state.switchedChats) form._flushDraftSave()
  clearTimeout(form._drafts._draftSaveTimer)
  form._drafts._draftSaveTimer = null
  const editedNotice = form.editingNotice
  form.resetForm({ afterSubmission: true })
  if (submittedEditingId) {
    form._restoreDraft()
    if (editedNotice) return form.dispatch("notice-updated")
    form.renderCommentHtml(html, { replaceExisting: true })
    return
  }
  restoreAfterSend(form, submission, state)
  if (html !== null) displayNewComment(form, html)
}

export function settleSubmission(form, { submittedDraft, submittedText }, commandSubmissionId, settlementUi) {
  form._drafts._pendingDraftSubmissions.delete(submittedDraft)
  form._hasRetried = false
  form.setSendingState(false)
  if (
    !submittedDraft.invalidated &&
    submittedDraft.namespace === chatDrafts.namespace()
  ) {
    form._restoreStashedDraft(submittedText)
  } else {
    form._drafts._stashedDraft = null
  }
  const announceSettlement = (failed) => {
    form.element.dispatchEvent(new CustomEvent('comments--form:submit-settled', {
      detail: { submissionId: commandSubmissionId, failed: failed === true },
    }))
  }
  settlementUi.then(announceSettlement, announceSettlement)
}
