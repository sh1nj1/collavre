import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [ "panel", "tabButton" ]
  static values = { activeTab: String }

  connect() {
    if (!this.hasActiveTabValue) {
      this.activeTabValue = this.panelTargets[0]?.dataset.tabName
    }
    this.showActive()
  }

  switch(event) {
    event.preventDefault()
    const tab = event.params?.tab || event.currentTarget.dataset.tabsTabParam
    if (!tab) return

    this.activeTabValue = tab
    this.showActive()
    this.updateUrl(tab)
  }

  showActive() {
    this.panelTargets.forEach((panel) => {
      panel.classList.toggle("active", panel.dataset.tabName === this.activeTabValue)
    })

    this.tabButtonTargets.forEach((button) => {
      button.classList.toggle("active", button.dataset.tabsTabParam === this.activeTabValue)
    })
  }

  updateUrl(tab) {
    if (typeof window === "undefined") return
    const url = new URL(window.location)
    url.searchParams.set("tab", tab)
    this.panelTargets.forEach((panel) => {
      if (panel.dataset.tabName !== tab && panel.dataset.tabPageParam) {
        url.searchParams.delete(panel.dataset.tabPageParam)
      }
    })
    // Keep the entry's existing state: Turbo Drive stores its
    // restorationIdentifier there and only restores a popped entry that still
    // carries one. Dropping it makes back navigation change the URL while the
    // page the user backed out of stays on screen.
    window.history.replaceState(window.history.state, "", url)
  }
}
