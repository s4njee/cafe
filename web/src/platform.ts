// Where the web app is running: the browser (talking to a Monterrey server) or
// Monterrey Desktop, which serves this same app and a local /api over its own
// scheme (desktop/app). Desktop differences live here and in DesktopActions.
import { api } from './api'

declare global {
  interface Window { __MONTERREY_DESKTOP__?: { version: number } }
}

export const desktop = Boolean(window.__MONTERREY_DESKTOP__)

export type Opened = { ids: string[]; failed: { path: string; name?: string; error: string }[]; cancelled?: boolean }
export type FolderScan = { path: string; added: number; updated: number; removed: number; failed: Opened['failed']; cancelled?: boolean }

/** Shows the system's Open dialog and adds the chosen books. */
export function pickFiles() {
  return api<Opened>('POST', '/api/local/pick-files')
}

/** Shows the system's folder dialog and adds the folder as a library folder. */
export function pickFolder() {
  return api<FolderScan>('POST', '/api/local/pick-folder')
}

/** Books dropped on the window or given on the command line (sent by the shell). */
export function onOpened(handler: (opened: Opened) => void) {
  const listener = (e: Event) => handler((e as CustomEvent<Opened>).detail)
  window.addEventListener('monterrey:opened', listener)
  return () => window.removeEventListener('monterrey:opened', listener)
}
