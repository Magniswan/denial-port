import Index from './index.vue'

export default class DenialPage extends $falcon.Page {
  onLoad(options) {
    super.onLoad(options)
    this.setRootComponent(Index)
  }

  beforeVueInstantiate(Vue) {
    Vue.prototype.denialWorkspace = globalThis.$workspace
    Vue.prototype.denialDataDir = globalThis.$dataDir
  }

  onHide() {
    if (this.$root) this.$root.stop()
    super.onHide()
  }

  onUnload() {
    if (this.$root) this.$root.stop()
    super.onUnload()
  }
}
