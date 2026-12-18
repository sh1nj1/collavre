/**
 * @jest-environment jsdom
 */
import { Application } from "@hotwired/stimulus"
import PromptMeterController, { estimateTokens } from "../prompt_meter_controller"

describe("PromptMeterController", () => {
  let application

  async function mount(value) {
    document.body.innerHTML = `
      <div data-controller="prompt-meter"
           data-prompt-meter-template-value="__COUNT__ / 8000 chars, ~__TOKENS__ tokens">
        <textarea data-prompt-meter-target="input" data-action="input->prompt-meter#update">${value}</textarea>
        <p data-prompt-meter-target="output"></p>
      </div>`
    application = Application.start()
    application.register("prompt-meter", PromptMeterController)
    await Promise.resolve()
  }

  afterEach(() => application?.stop())

  it("estimates Latin text at four characters per token and other text at one", () => {
    expect(estimateTokens("")).toBe(0)
    expect(estimateTokens("abcdefgh")).toBe(2)
    expect(estimateTokens("abcde")).toBe(2)
    expect(estimateTokens("콜라브")).toBe(3)
    expect(estimateTokens("abcd콜라브")).toBe(4)
  })

  it("shows the length and estimate on connect and as the text changes", async () => {
    await mount("abcdefgh")
    const output = document.querySelector("p")
    expect(output.textContent).toBe("8 / 8000 chars, ~2 tokens")

    const input = document.querySelector("textarea")
    input.value = "콜라브"
    input.dispatchEvent(new Event("input"))
    expect(output.textContent).toBe("3 / 8000 chars, ~3 tokens")
  })
})
