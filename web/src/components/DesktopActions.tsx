import { useEffect, useState } from 'react'
import type { BookDetail } from '../api'
import {
  downloadBook, libraryChanged, onOpened, pickFiles, pickFolder, removeDownload, type Opened, type ServerStatus,
} from '../platform'
import styles from '../pages/pages.module.css'

function navigate(path: string) {
  history.pushState(null, '', path)
  dispatchEvent(new PopStateEvent('popstate'))
}

function describe(failed: Opened['failed']) {
  const first = failed[0]
  const name = first.name ?? first.path.split(/[\\/]/).pop()
  return failed.length === 1 ? `${name} couldn't be opened: ${first.error}` : `${failed.length} files couldn't be opened (${name}: ${first.error}).`
}

/** Open… and Add folder, for the library header and the empty library. */
export function DesktopActions({ large = false }: { large?: boolean }) {
  const [busy, setBusy] = useState(false)
  const [notice, setNotice] = useState('')

  useEffect(() => onOpened((opened) => {
    if (opened.failed.length) setNotice(describe(opened.failed))
    if (opened.ids.length) navigate(`/read/${encodeURIComponent(opened.ids[0])}`)
    else if (!opened.failed.length) dispatchEvent(new Event('monterrey:library-changed'))
  }), [])

  async function run(action: () => Promise<Opened | { cancelled?: boolean; failed: Opened['failed']; added?: number }>) {
    setBusy(true)
    setNotice('')
    try {
      const result = await action()
      if (result.cancelled) return
      if (result.failed.length) setNotice(describe(result.failed))
      if ('ids' in result && result.ids.length) navigate(`/read/${encodeURIComponent(result.ids[0])}`)
      else dispatchEvent(new Event('monterrey:library-changed'))
    } catch (e) {
      setNotice((e as Error).message)
    } finally {
      setBusy(false)
    }
  }

  const button = large ? styles.primaryButton : styles.secondaryButton
  return <>
    <button type="button" className={button} disabled={busy} onClick={() => { void run(pickFiles) }}>Open…</button>
    <button type="button" className={styles.secondaryButton} disabled={busy} onClick={() => { void run(pickFolder) }}>Add folder</button>
    {notice && <p className={styles.error} role="alert">{notice}</p>}
  </>
}

/** Shown in place of the shelves when the library is empty. */
export function DesktopWelcome() {
  return <div className={styles.welcome}>
    <p className="t-card-title">Your library is empty</p>
    <p className={`t-body ${styles.secondary}`}>Open an EPUB, CBZ or CBR file, or add a folder of books. You can also drop files on this window.</p>
    <div className={styles.welcomeActions}><DesktopActions large /></div>
    <a href="/server" className={styles.linkButton} onClick={(e) => { e.preventDefault(); navigate('/server') }}>
      Or connect to a Monterrey server
    </a>
  </div>
}

/** The header link to the Server page. */
export function ServerLink({ status }: { status?: ServerStatus }) {
  const label = status?.state === 'expired' ? 'Server · sign in' : 'Server'
  const title = status?.account
    ? `${status.account.name} (${status.account.label}), ${status.state}`
    : 'Connect to a Monterrey server'
  return <a href="/server" className={`t-tab ${styles.navLink} ${styles.accountLink}`} title={title}
    onClick={(e) => { if (!e.ctrlKey && !e.metaKey && !e.shiftKey && !e.altKey) { e.preventDefault(); navigate('/server') } }}>
    {label}
  </a>
}

/** Book detail: download a server book for offline reading, or remove the download. */
export function DesktopBookActions({ book, onChange }: { book: BookDetail; onChange: () => void }) {
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const where = book.desktop
  if (!where?.server) return null

  async function run(action: () => Promise<unknown>) {
    setBusy(true)
    setError('')
    try {
      await action()
      libraryChanged()
      onChange()
    } catch (e) {
      setError((e as Error).message)
    } finally {
      setBusy(false)
    }
  }

  if (!where.local) return <>
    <button type="button" className={styles.secondaryButton} disabled={busy}
      onClick={() => { void run(() => downloadBook(book.id)) }}>{busy ? 'Downloading…' : 'Download'}</button>
    <p className={`t-caption ${styles.tertiary} ${styles.serverNote}`}>
      {error || `On ${where.serverName}. Download it to read without the server.`}
    </p>
  </>
  if (!where.downloaded) return null
  return <>
    <button type="button" className={styles.secondaryButton} disabled={busy}
      onClick={() => { void run(() => removeDownload(book.id)) }}>Remove download</button>
    {error && <p className={`${styles.error} ${styles.serverNote}`} role="alert">{error}</p>}
  </>
}
