/**
 * @jest-environment jsdom
 */
import { Application } from "@hotwired/stimulus"
import { jest } from "@jest/globals"

jest.unstable_mockModule("../../lib/api/csrf_fetch", () => ({ default: jest.fn() }))
const { default: ReactionPickerController } = await import("../reaction_picker_controller")
const { default: CommentController } = await import("../comment_controller")

describe("ReactionPickerController", () => {
  let application
  let picker
  let frames

  function commentController(reactedEmojis = []) {
    const element = document.createElement("div")
    element.innerHTML = `
      <button class="add-reaction-btn" type="button" aria-expanded="false"></button>
      ${reactedEmojis.map((emoji) => `<button class="comment-reaction" data-emoji="${emoji}" data-reacted="true"></button>`).join("")}
      <button class="comment-reaction" data-emoji="😢" data-reacted="false"></button>`
    document.body.appendChild(element)
    const controller = Object.create(CommentController.prototype)
    Object.defineProperty(controller, "element", { value: element })
    controller.submitReaction = jest.fn()
    return { controller, trigger: element.querySelector(".add-reaction-btn") }
  }

  function clickTrigger({ controller, trigger }) {
    controller.triggerReactionPicker({
      preventDefault: jest.fn(), stopPropagation: jest.fn(), currentTarget: trigger
    })
  }

  function emojiButton(emoji) {
    return picker.querySelector(`[data-emoji="${emoji}"]`)
  }

  beforeEach(async () => {
    frames = []
    window.requestAnimationFrame = (callback) => frames.push(callback)
    document.body.innerHTML = `
      <div id="global-reaction-picker" hidden data-controller="reaction-picker"
           data-action="click@window->reaction-picker#handleClickOutside">
        <button type="button" data-emoji="👍" data-action="click->reaction-picker#select"></button>
        <button type="button" data-emoji="😢" data-action="click->reaction-picker#select"></button>
      </div>`
    application = Application.start()
    application.register("reaction-picker", ReactionPickerController)
    await Promise.resolve()
    picker = document.getElementById("global-reaction-picker")
  })

  afterEach(async () => {
    document.body.innerHTML = ""
    await Promise.resolve()
    application.stop()
  })

  it("opens on the first trigger click and closes on the second", () => {
    const comment = commentController()

    clickTrigger(comment)
    expect(picker.hidden).toBe(false)
    expect(comment.trigger.getAttribute("aria-expanded")).toBe("true")

    clickTrigger(comment)
    expect(picker.hidden).toBe(true)
    expect(comment.trigger.getAttribute("aria-expanded")).toBe("false")

    clickTrigger(comment)
    expect(picker.hidden).toBe(false)
  })

  it("moves to another message's trigger instead of closing", () => {
    const first = commentController()
    const second = commentController()

    clickTrigger(first)
    clickTrigger(second)

    expect(picker.hidden).toBe(false)
    expect(first.trigger.getAttribute("aria-expanded")).toBe("false")
    expect(second.trigger.getAttribute("aria-expanded")).toBe("true")
  })

  it("positions the picker on the next frame unless it was closed meanwhile", () => {
    const comment = commentController()

    clickTrigger(comment)
    expect(frames).toHaveLength(1)
    frames.shift()()
    expect(picker.style.top).toBe("10px")

    picker.style.top = ""
    clickTrigger(comment)
    clickTrigger(comment)
    clickTrigger(comment)
    picker.hidden = true
    frames.forEach((frame) => frame())
    expect(picker.style.top).toBe("")
  })

  it("highlights the emojis the user already reacted with", () => {
    clickTrigger(commentController(["👍"]))

    expect(emojiButton("👍").classList.contains("reacted")).toBe(true)
    expect(emojiButton("👍").getAttribute("aria-pressed")).toBe("true")
    expect(emojiButton("😢").classList.contains("reacted")).toBe(false)
    expect(emojiButton("😢").getAttribute("aria-pressed")).toBe("false")

    clickTrigger(commentController())
    expect(emojiButton("👍").classList.contains("reacted")).toBe(false)
  })

  it("adds a new reaction and removes one the user already has", () => {
    const comment = commentController(["👍"])

    clickTrigger(comment)
    emojiButton("😢").click()
    expect(comment.controller.submitReaction).toHaveBeenLastCalledWith("😢", false)
    expect(picker.hidden).toBe(true)
    expect(comment.trigger.getAttribute("aria-expanded")).toBe("false")

    clickTrigger(comment)
    emojiButton("👍").click()
    expect(comment.controller.submitReaction).toHaveBeenLastCalledWith("👍", true)
  })

  it("ignores a selection when no message is attached", () => {
    const comment = commentController()
    picker.hidden = false
    emojiButton("👍").click()
    expect(comment.controller.submitReaction).not.toHaveBeenCalled()
    expect(picker.hidden).toBe(true)
  })

  it("closes on an outside click but not on a click inside", () => {
    const comment = commentController()

    document.body.click()
    expect(picker.hidden).toBe(true)

    clickTrigger(comment)
    picker.click()
    expect(picker.hidden).toBe(false)

    document.body.click()
    expect(picker.hidden).toBe(true)
    expect(comment.trigger.getAttribute("aria-expanded")).toBe("false")
  })

  it("stops listening for open requests after disconnect", async () => {
    picker.removeAttribute("data-controller")
    await Promise.resolve()
    clickTrigger(commentController())
    expect(picker.hidden).toBe(true)
  })
})
