import { useRef, useState, type DragEvent } from 'react'
import { api, detailHref } from '../api'
import styles from './pages.module.css'

type Result = { name: string; id: string } | { name: string; error: string }

export function BookUploads({ onComplete }: { onComplete: () => void }) {
  const input = useRef<HTMLInputElement>(null)
  const busy = useRef(false)
  const [dragging, setDragging] = useState(false)
  const [current, setCurrent] = useState('')
  const [results, setResults] = useState<Result[]>([])

  async function upload(files: File[]) {
    if (!files.length || busy.current) return
    busy.current = true
    setResults([])
    let added = false
    for (const file of files) {
      setCurrent(file.name)
      try {
        const { id } = await api<{ id: string }>('POST', `/api/admin/uploads?${new URLSearchParams({ filename: file.name })}`, file)
        setResults((items) => [...items, { name: file.name, id }])
        added = true
      } catch (error) {
        const message = error instanceof Error ? error.message : 'Upload failed.'
        setResults((items) => [...items, { name: file.name, error: message }])
      }
    }
    busy.current = false
    setCurrent('')
    if (added) onComplete()
  }

  function dragOver(event: DragEvent) {
    if (!event.dataTransfer.types.includes('Files')) return
    event.preventDefault()
    event.dataTransfer.dropEffect = busy.current ? 'none' : 'copy'
    setDragging(!busy.current)
  }

  return <section className={styles.uploads} aria-labelledby="upload-heading">
    <h3 className="t-card-title" id="upload-heading">Upload books</h3>
    <div className={styles.dropZone} data-dragging={dragging || undefined}
      onDragOver={dragOver}
      onDragLeave={(event) => {
        if (!(event.relatedTarget instanceof Node) || !event.currentTarget.contains(event.relatedTarget)) setDragging(false)
      }}
      onDrop={(event) => {
        event.preventDefault()
        setDragging(false)
        void upload(Array.from(event.dataTransfer.files))
      }}>
      <p>Drop EPUB or CBZ files here.</p>
      <input type="file" aria-label="Book files" accept=".epub,.cbz" multiple hidden ref={input} onChange={(event) => {
        const files = Array.from(event.currentTarget.files ?? [])
        event.currentTarget.value = ''
        void upload(files)
      }} />
      <button type="button" className={styles.secondaryButton} disabled={Boolean(current)}
        onClick={() => input.current?.click()}>Choose files</button>
    </div>
    <div role="status" aria-live="polite">
      {current && <p>Uploading {current}…</p>}
      {results.length > 0 && <ul className={styles.uploadResults}>
        {results.map((result, index) => <li key={index}>
          {'id' in result
            ? <><a className={styles.linkButton} href={detailHref(result.id)}>{result.name}</a> added to Uploads.</>
            : <>{result.name} · {result.error}</>}
        </li>)}
      </ul>}
    </div>
  </section>
}
