import DenialPage from '../index/index.js'

// Both entry points let the Falcon page own and reap the same native worker.
export default class DesktopPage extends DenialPage {
  beforeVueInstantiate(Vue) {
    super.beforeVueInstantiate(Vue)
    Vue.prototype.denialShortcut = true
  }
}
