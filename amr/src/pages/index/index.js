import Index from './index.vue'

export default class DenialPage extends $falcon.Page {
  onLoad(options) {
    super.onLoad(options)
    this.setRootComponent(Index)
  }

  beforeVueInstantiate(Vue) {
    Vue.prototype.denialWorkspace = globalThis.$workspace
    Vue.prototype.denialDataDir = globalThis.$dataDir
    Vue.prototype.denialShortcut = false
  }

  onShow() {
    super.onShow()
    if (this.$root) this.$root.resume()
  }

  onHide() {
    if (this.$root) this.$root.suspend()
    super.onHide()
  }

  onUnload() {
    if (this.$root) this.$root.suspend(true)
    super.onUnload()
  }
}
