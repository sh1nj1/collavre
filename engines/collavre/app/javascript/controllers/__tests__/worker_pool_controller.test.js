/**
 * @jest-environment jsdom
 */
import { Application } from "@hotwired/stimulus"
import WorkerPoolController from "../worker_pool_controller"

test("thread warning reserves two connections and clears at capacity or in Fiber mode", async () => {
  document.body.innerHTML = `
    <form><fieldset data-controller="worker-pool" data-worker-pool-size-value="39"
                    data-worker-pool-warning-value="DB_POOL=__REQUIRED__"
                    data-action="input->worker-pool#update change->worker-pool#update">
      <select name="ai_worker_mode"><option>thread</option><option>fiber</option></select>
      <input type="number" name="ai_worker_threads" value="60">
      <p data-worker-pool-target="output"></p>
    </fieldset></form>`
  const application = Application.start()
  application.register("worker-pool", WorkerPoolController)
  try {
    await Promise.resolve()
    const output = document.querySelector("p")
    const { ai_worker_mode: mode, ai_worker_threads: threads } = document.forms[0].elements
    expect(output.textContent).toBe("DB_POOL=62")
    threads.value = "37"
    threads.dispatchEvent(new Event("input", { bubbles: true }))
    expect(output.hidden).toBe(true)
    threads.value = "38"
    threads.dispatchEvent(new Event("input", { bubbles: true }))
    expect(output.textContent).toBe("DB_POOL=40")
    mode.value = "fiber"
    mode.dispatchEvent(new Event("change", { bubbles: true }))
    expect(output.textContent).toBe("")
  } finally {
    application.stop()
  }
})
