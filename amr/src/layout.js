import { displayConfig } from 'denial_port'

// Falcon reports logical screen dimensions before the panel's scanout rotation.
export function displayLayout() {
  try {
    const screen = JSON.parse(displayConfig()).screen
    if (screen.width > 0 && screen.height > 0) {
      const aspect = screen.width / screen.height
      const compact = aspect < 1.55
      const viewport = compact ? Math.max(360, Math.ceil(380 * aspect)) : Math.max(750, Math.ceil(200 * aspect))
      return { compact, viewport, height: Math.floor(viewport / aspect) }
    }
  } catch (error) { /* Older landscape firmwares can omit the optional geometry file. */ }
  return { compact: false, viewport: 750, height: 200 }
}
