// Spike S0.3.2 / S0.3.3: render an EPUB streamed by the Go server (RWPM) with
// Readium ts-toolkit, in Paper styling, and expose Locators for portability tests.
// Open at /spike/reader. Requires the server to run with MONTERREY_SPIKE_LIBRARY.
import { EpubNavigator, TextAlignment, type EpubNavigatorListeners } from '@readium/navigator'
import { HttpFetcher, Locator, Manifest, Publication } from '@readium/shared'
import { useCallback, useEffect, useRef, useState } from 'react'
import { readerThemes, type ReaderThemeName } from '../styles/tokens'
import styles from './SpikeReader.module.css'

type Entry = { id: string; path: string; title?: string; error?: string }

const noop = () => {}

function preferencesFor(theme: ReaderThemeName, fontSize: number) {
  const t = readerThemes[theme]
  return {
    backgroundColor: t.bg,
    textColor: t.ink,
    fontFamily: 'Literata',
    fontSize,
    lineHeight: 1.65,
    textAlign: TextAlignment.justify,
    hyphens: true,
    selectionBackgroundColor: t.isDark ? 'rgba(224,160,74,0.35)' : '#F0D9B8',
  }
}

export default function SpikeReader() {
  const [entries, setEntries] = useState<Entry[]>([])
  const [id, setId] = useState(() => new URLSearchParams(location.search).get('id') ?? '')
  const [title, setTitle] = useState('')
  const [locator, setLocator] = useState<Locator>()
  const [total, setTotal] = useState(0)
  const [theme, setTheme] = useState<ReaderThemeName>('paper')
  const [fontSize, setFontSize] = useState(1)
  const [jump, setJump] = useState('')
  const [error, setError] = useState('')
  const container = useRef<HTMLDivElement>(null)
  const nav = useRef<EpubNavigator | null>(null)

  useEffect(() => {
    fetch('/spike/pubs/')
      .then((r) => (r.ok ? r.json() : Promise.reject(new Error(`${r.status} ${r.statusText}`))))
      .then(setEntries)
      .catch((e) => setError(`Could not list publications (is MONTERREY_SPIKE_LIBRARY set?): ${e}`))
  }, [])

  // Open the selected publication.
  useEffect(() => {
    if (!id || !container.current) return
    let cancelled = false
    let n: EpubNavigator | undefined
    // Each navigator gets its own host element: React StrictMode runs this effect
    // twice in development, and two navigators sharing one container break each
    // other's frames so neither finishes loading.
    const host = document.createElement('div')
    host.className = styles.host
    container.current.appendChild(host)
    ;(async () => {
      setError('')
      const manifestUrl = new URL(`/spike/pubs/${id}/manifest.json`, location.href).href
      const manifest = Manifest.deserialize(await (await fetch(manifestUrl)).json())
      if (!manifest) throw new Error('manifest did not deserialize')
      manifest.setSelfLink(manifestUrl)
      const pub = new Publication({ manifest, fetcher: new HttpFetcher(undefined, manifestUrl) })
      const posJson = await (await fetch(new URL('~readium/positions.json', manifestUrl))).json()
      const positions: Locator[] = (posJson.positions as unknown[])
        .map((p) => Locator.deserialize(p))
        .filter((p): p is Locator => !!p)
      if (cancelled) return

      let initial: Locator | undefined
      const fromUrl = new URLSearchParams(location.search).get('loc')
      if (fromUrl) initial = Locator.deserialize(JSON.parse(fromUrl))

      const listeners: EpubNavigatorListeners = {
        frameLoaded: noop,
        positionChanged: (l) => setLocator(l),
        viewportChanged: noop,
        timelineItemChanged: noop,
        tap: (e) => {
          // Paper reader: left/right third turns the page.
          const third = window.innerWidth / 3
          if (e.x < third) nav.current?.goBackward(true, noop)
          else if (e.x > 2 * third) nav.current?.goForward(true, noop)
          else return false
          return true
        },
        click: () => false,
        zoom: noop,
        miscPointer: noop,
        scroll: noop,
        customEvent: noop,
        handleLocator: () => false,
        textSelected: noop,
        contentProtection: noop,
        contextMenu: noop,
        peripheral: noop,
      }
      const origin = location.origin
      n = new EpubNavigator(host, pub, listeners, positions, initial, {
        preferences: preferencesFor(theme, fontSize),
        defaults: {},
        injectables: {
          rules: [
            {
              resources: [/\.x?html$/i, /.*/],
              append: [{ as: 'link', rel: 'stylesheet', url: `${origin}/fonts/reader-fonts.css` }],
            },
          ],
          allowedDomains: [origin],
        },
      })
      nav.current = n
      await n.load()
      if (cancelled) return
      // Spike-only: lets the browser console / automated checks drive the navigator.
      ;(window as unknown as { __nav?: EpubNavigator }).__nav = n
      setTitle(manifest.metadata.title.getTranslation() ?? '')
      setTotal(positions.length)
    })().catch((e) => setError(String(e)))

    return () => {
      cancelled = true
      if (nav.current === n) nav.current = null
      void n?.destroy()
      host.remove()
    }
    // Theme/font changes are applied via submitPreferences below, not by reopening.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [id])

  useEffect(() => {
    void nav.current?.submitPreferences(preferencesFor(theme, fontSize) as never)
  }, [theme, fontSize])

  const onKey = useCallback((e: KeyboardEvent) => {
    if (e.target instanceof HTMLTextAreaElement || e.target instanceof HTMLSelectElement) return
    if (e.key === 'ArrowRight') nav.current?.goForward(true, noop)
    if (e.key === 'ArrowLeft') nav.current?.goBackward(true, noop)
  }, [])
  useEffect(() => {
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [onKey])

  const locJson = locator ? JSON.stringify(locator.serialize()) : ''
  const position = locator?.locations.position
  const pct = locator?.locations.totalProgression

  return (
    <div
      className={styles.shell}
      data-reader-theme={theme}
      data-theme={readerThemes[theme].isDark ? 'paper-night' : 'paper'}
    >
      <header className={styles.top}>
        <select value={id} onChange={(e) => setId(e.target.value)} aria-label="Book">
          <option value="">Choose a book…</option>
          {entries.map((e) => (
            <option key={e.id} value={e.id} disabled={!!e.error}>
              {e.title || e.path}
              {e.error ? ' (cannot open)' : ''}
            </option>
          ))}
        </select>
        <span className={styles.title}>{title}</span>
        <select value={theme} onChange={(e) => setTheme(e.target.value as ReaderThemeName)} aria-label="Theme">
          {Object.entries(readerThemes).map(([k, v]) => (
            <option key={k} value={k}>
              {v.label}
            </option>
          ))}
        </select>
        <button onClick={() => setFontSize((s) => Math.max(0.7, +(s - 0.1).toFixed(1)))}>A−</button>
        <button onClick={() => setFontSize((s) => Math.min(2, +(s + 0.1).toFixed(1)))}>A+</button>
      </header>

      {error && <p className={styles.error}>{error}</p>}
      <div ref={container} className={styles.page} />

      <footer className={styles.footer}>
        <div className={styles.track}>
          <div className={styles.fill} style={{ width: `${(pct ?? 0) * 100}%` }} />
        </div>
        <div className={styles.footRow}>
          <span>{position ? `Page ${position} of ${total}` : ''}</span>
          <span>{pct != null ? `${(pct * 100).toFixed(1)}%` : ''}</span>
        </div>
        <details className={styles.debug}>
          <summary>Locator (S0.3.3)</summary>
          <textarea readOnly value={locJson} rows={3} data-testid="current-locator" />
          <textarea
            placeholder="Paste a Locator JSON and press Go"
            value={jump}
            onChange={(e) => setJump(e.target.value)}
            rows={3}
          />
          <button
            onClick={() => {
              const l = Locator.deserialize(JSON.parse(jump))
              if (l) nav.current?.go(l, false, noop)
            }}
          >
            Go
          </button>
        </details>
      </footer>
    </div>
  )
}
