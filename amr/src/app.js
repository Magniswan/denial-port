import { displayLayout } from './layout.js'

export default class App extends $falcon.App {
  onLaunch(options) {
    super.onLaunch(options)
    this.setViewPort(displayLayout().viewport)
  }
}
