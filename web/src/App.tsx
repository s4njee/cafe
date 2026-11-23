import { useEffect, useState } from 'react'
import styles from './App.module.css'
import { BookCover } from './components/BookCover'
import { applyTheme, loadTheme, type ThemeChoice } from './theme'

// Static preview of the Library in the Paper design (M0). Real data arrives with the API in M1/M4.
const SHELF: [string, string, number][] = [
  ['Persuasion', 'Jane Austen', 1],
  ['Moby-Dick', 'Herman Melville', 0.12],
  ['Walden', 'H. D. Thoreau', 0.61],
  ['Jane Eyre', 'Charlotte Brontë', 0],
  ['The Age of Innocence', 'Edith Wharton', 0.88],
  ['North and South', 'Elizabeth Gaskell', 0],
  ['Bleak House', 'Charles Dickens', 0.27],
  ['My Ántonia', 'Willa Cather', 0],
]

const TABS = ['Reading', 'Want to read', 'Finished', 'Collections']

export default function App() {
  const [theme, setTheme] = useState<ThemeChoice>(loadTheme)
  const [tab, setTab] = useState(0)

  useEffect(() => applyTheme(theme), [theme])

  return (
    <main className={styles.page}>
      <header className={styles.header}>
        <h1 className="t-screen-title">Library</h1>
        <div className={styles.headerActions}>
          <button className={styles.circleButton} aria-label="Search">
            <span className={styles.searchGlyph} />
          </button>
          <div className={`${styles.avatar} t-avatar`} aria-hidden>
            A
          </div>
        </div>
      </header>

      <nav className={styles.tabs} role="tablist">
        {TABS.map((label, i) => (
          <button
            key={label}
            role="tab"
            aria-selected={i === tab}
            className={`${styles.tab} t-tab`}
            onClick={() => setTab(i)}
          >
            {label}
          </button>
        ))}
      </nav>

      <section className={styles.continueCard} aria-label="Continue reading Middlemarch">
        <BookCover title="Middlemarch" author="George Eliot" size="card" />
        <div className={styles.continueText}>
          <div className={`t-eyebrow ${styles.accent}`}>Continue reading</div>
          <div className="t-card-title">Middlemarch</div>
          <div className={`t-body ${styles.secondary}`}>Book II · Chapter 11 · 23 min left in chapter</div>
          <div className={styles.progressRow}>
            <div className={styles.track}>
              <div className={styles.fill} style={{ width: '34%' }} />
            </div>
            <span className={`t-status ${styles.secondary}`}>34%</span>
          </div>
        </div>
      </section>

      <div className={styles.shelfHeader}>
        <h2 className="t-section-title">On your shelf</h2>
        <span className={`t-label ${styles.tertiary}`}>Recent ▾</span>
      </div>

      <ul className={styles.grid}>
        {SHELF.map(([title, author, pct]) => (
          <li key={title} className={styles.gridItem}>
            <BookCover title={title} author={author} />
            <div className={styles.shelfTrack}>
              <div className={styles.shelfFill} style={{ width: `${pct * 100}%` }} />
            </div>
          </li>
        ))}
      </ul>

      <footer className={styles.themeSwitch}>
        <span className={`t-eyebrow ${styles.tertiary}`}>Theme</span>
        {(['system', 'paper', 'paper-night'] as const).map((t) => (
          <button
            key={t}
            className={`${styles.themeButton} t-label`}
            aria-pressed={theme === t}
            onClick={() => setTheme(t)}
          >
            {t === 'system' ? 'System' : t === 'paper' ? 'Paper' : 'Night'}
          </button>
        ))}
      </footer>
    </main>
  )
}
