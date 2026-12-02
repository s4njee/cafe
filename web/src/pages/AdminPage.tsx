import { useEffect, useState, type FormEvent } from 'react'
import { api, ApiError, type AdminLibrary, type Device, type ScanError, type User } from '../api'
import { BookUploads } from './BookUploads'
import { PasswordForm } from './PasswordForm'
import styles from './pages.module.css'

const when = (unix?: number) => (unix ? new Date(unix * 1000).toLocaleString() : '—')

export function AdminPage({ me }: { me: User }) {
  const [libs, setLibs] = useState<AdminLibrary[]>([])
  const [errors, setErrors] = useState<ScanError[]>([])
  const [users, setUsers] = useState<User[]>([])
  const [devices, setDevices] = useState<Device[]>([])
  const [message, setMessage] = useState('')

  const [version, setVersion] = useState(0)
  const reload = () => setVersion((v) => v + 1)

  useEffect(() => {
    let cancelled = false
    Promise.all([
      me.isAdmin ? api<AdminLibrary[]>('GET', '/api/admin/libraries') : Promise.resolve([]),
      me.isAdmin ? api<ScanError[]>('GET', '/api/admin/errors') : Promise.resolve([]),
      me.isAdmin ? api<User[]>('GET', '/api/admin/users') : Promise.resolve([]),
      api<Device[]>('GET', '/api/me/devices'),
    ])
      .then(([l, e, u, d]) => {
        if (cancelled) return
        setLibs(l)
        setErrors(e)
        setUsers(u)
        setDevices(d)
      })
      .catch((e) => !cancelled && setMessage(String(e.message ?? e)))
    return () => {
      cancelled = true
    }
  }, [me.isAdmin, version])

  async function act(fn: () => Promise<unknown>, ok?: string) {
    setMessage('')
    try {
      await fn()
      if (ok) setMessage(ok)
      reload()
    } catch (e) {
      setMessage(e instanceof ApiError ? e.message : String(e))
    }
  }

  return (
    <div className={styles.admin}>
      {message && (
        <p className={styles.notice} role="status">
          {message}
        </p>
      )}

      {me.isAdmin && (
        <section>
          <div className={styles.sectionHeader}>
            <h2 className="t-section-title">Libraries</h2>
            <button
              className={styles.secondaryButton}
              onClick={() =>
                act(async () => {
                  await api('POST', '/api/admin/scan', {})
                  setTimeout(reload, 1500)
                }, 'Rescan started.')
              }
            >
              Rescan now
            </button>
          </div>
          <table className={styles.table}>
            <thead>
              <tr>
                <th>Name</th>
                <th>Folder</th>
                <th>Books</th>
                <th>Missing</th>
                <th>Unreadable</th>
                <th>Last scan</th>
              </tr>
            </thead>
            <tbody>
              {libs.map((l) => (
                <tr key={l.id}>
                  <td>{l.name}</td>
                  <td className={styles.mono}>{l.root}</td>
                  <td>{l.books}</td>
                  <td>{l.missing}</td>
                  <td>{l.errors}</td>
                  <td>{l.scanError ? <span className={styles.errorText}>{l.scanError}</span> : when(l.scanFinishedAt)}</td>
                </tr>
              ))}
            </tbody>
          </table>
          {libs.some((lib) => lib.writable) && <BookUploads onComplete={reload} />}
          {errors.length > 0 && (
            <details className={styles.details}>
              <summary className="t-label">{errors.length} file(s) could not be read</summary>
              <ul>
                {errors.map((e) => (
                  <li key={e.library + e.path}>
                    <span className={styles.mono}>
                      {e.library}/{e.path}
                    </span>{' '}
                    — {e.error}
                  </li>
                ))}
              </ul>
            </details>
          )}
        </section>
      )}

      {me.isAdmin && (
        <section>
          <h2 className="t-section-title">Readers</h2>
          <table className={styles.table}>
            <thead>
              <tr>
                <th>Username</th>
                <th>Role</th>
                <th>Status</th>
                <th />
              </tr>
            </thead>
            <tbody>
              {users.map((u) => (
                <tr key={u.id}>
                  <td>{u.username}</td>
                  <td>{u.isAdmin ? 'Admin' : 'Reader'}</td>
                  <td>{u.disabled ? 'Disabled' : 'Active'}</td>
                  <td className={styles.rowActions}>
                    {u.id !== me.id && (
                      <>
                        <button
                          className={styles.linkButton}
                          onClick={() => act(() => api('PATCH', `/api/admin/users/${u.id}`, { disabled: !u.disabled }))}
                        >
                          {u.disabled ? 'Enable' : 'Disable'}
                        </button>
                        <button
                          className={styles.linkButton}
                          onClick={() => {
                            const pw = prompt(`New password for ${u.username} (at least 10 characters):`)
                            if (pw) act(() => api('POST', `/api/admin/users/${u.id}/password`, { password: pw }), 'Password reset.')
                          }}
                        >
                          Reset password
                        </button>
                        <button
                          className={styles.linkButton}
                          onClick={() => {
                            if (confirm(`Delete ${u.username} and their reading history? This can't be undone.`))
                              act(() => api('DELETE', `/api/admin/users/${u.id}`), 'Deleted.')
                          }}
                        >
                          Delete
                        </button>
                      </>
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
          <NewUserForm onCreate={(body) => act(() => api('POST', '/api/admin/users', body), `Created ${body.username}.`)} />
        </section>
      )}

      <section>
        <h2 className="t-section-title">Password</h2>
        <PasswordForm me={me} onChanged={(text) => {
          setMessage(text)
          reload()
        }} />
      </section>

      <section>
        <h2 className="t-section-title">Your devices</h2>
        <table className={styles.table}>
          <thead>
            <tr>
              <th>Name</th>
              <th>Type</th>
              <th>Last used</th>
              <th />
            </tr>
          </thead>
          <tbody>
            {devices.map((d) => (
              <tr key={d.id}>
                <td>
                  {d.name || 'Unnamed'} {d.current && <span className={styles.badge}>this browser</span>}
                </td>
                <td>{d.kind === 'device' ? `App (${d.platform || 'unknown'})` : 'Web session'}</td>
                <td>{when(d.lastUsedAt)}</td>
                <td className={styles.rowActions}>
                  {!d.current && (
                    <button className={styles.linkButton} onClick={() => act(() => api('DELETE', `/api/me/devices/${d.id}`), 'Signed out.')}>
                      Sign out
                    </button>
                  )}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>
    </div>
  )
}

function NewUserForm({ onCreate }: { onCreate: (b: { username: string; password: string; isAdmin: boolean }) => Promise<void> }) {
  const [username, setUsername] = useState('')
  const [password, setPassword] = useState('')
  const [isAdmin, setIsAdmin] = useState(false)
  async function submit(e: FormEvent) {
    e.preventDefault()
    await onCreate({ username, password, isAdmin })
    setUsername('')
    setPassword('')
    setIsAdmin(false)
  }
  return (
    <form className={styles.inlineForm} onSubmit={submit}>
      <input placeholder="Username" value={username} onChange={(e) => setUsername(e.target.value)} required aria-label="New username" />
      <input
        placeholder="Password (10+ characters)"
        type="password"
        autoComplete="new-password"
        minLength={10}
        value={password}
        onChange={(e) => setPassword(e.target.value)}
        required
        aria-label="New password"
      />
      <label className="t-label">
        <input type="checkbox" checked={isAdmin} onChange={(e) => setIsAdmin(e.target.checked)} /> Admin
      </label>
      <button className={styles.secondaryButton}>Add reader</button>
    </form>
  )
}
