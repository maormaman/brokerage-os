import { useState, type ReactNode } from 'react'
import { label } from '../lib/format'

export function PageHead({ title, sub, actions }: { title: string; sub?: ReactNode; actions?: ReactNode }) {
  return (
    <header className="pagehead">
      <div>
        <h1>{title}</h1>
        {sub && <p className="sub">{sub}</p>}
      </div>
      {actions && <div className="actions">{actions}</div>}
    </header>
  )
}

export function Loading({ error, loading }: { error?: string | null; loading?: boolean }) {
  if (error) return <p className="error">Could not load: {error}</p>
  if (loading) return <p className="muted">Loading…</p>
  return null
}

export function Empty({ children }: { children: ReactNode }) {
  return <p className="empty">{children}</p>
}

export function Pill({ value, kind }: { value?: string | null; kind?: string }) {
  if (!value) return null
  return <span className={`pill ${kind ?? ''} s-${value}`}>{label(value)}</span>
}

export function Stat({ k, v, note }: { k: string; v: ReactNode; note?: ReactNode }) {
  return (
    <div className="stat">
      <div className="k">{k}</div>
      <div className="v">{v}</div>
      {note && <div className="note">{note}</div>}
    </div>
  )
}

export type Field = {
  name: string
  label: string
  type?: 'text' | 'number' | 'date' | 'email' | 'tel' | 'textarea' | 'select' | 'checkbox'
  options?: readonly (string | { value: string; label: string })[]
  required?: boolean
  placeholder?: string
  initial?: string | boolean
  half?: boolean
}

export type Values = Record<string, string | boolean>

/** A modal form. onSubmit returns an error message, or null when it saved. */
export function FormModal({ title, fields, onSubmit, onClose, submitLabel = 'Save' }: {
  title: string
  fields: Field[]
  onSubmit: (v: Values) => Promise<string | null>
  onClose: () => void
  submitLabel?: string
}) {
  const [values, setValues] = useState<Values>(() =>
    Object.fromEntries(fields.map((f) => [f.name, f.initial ?? (f.type === 'checkbox' ? false : '')])))
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const set = (k: string, v: string | boolean) => setValues((s) => ({ ...s, [k]: v }))

  return (
    <div className="backdrop" onMouseDown={(e) => e.target === e.currentTarget && onClose()}>
      <form
        className="modal"
        onSubmit={async (e) => {
          e.preventDefault()
          setBusy(true)
          setError(null)
          const err = await onSubmit(values)
          setBusy(false)
          if (err) setError(err)
          else onClose()
        }}
      >
        <h2>{title}</h2>
        <div className="grid">
          {fields.map((f) => (
            <label key={f.name} className={f.half ? 'half' : f.type === 'checkbox' ? 'check' : ''}>
              {f.type !== 'checkbox' && <span>{f.label}{f.required && ' *'}</span>}
              {f.type === 'textarea' ? (
                <textarea value={values[f.name] as string} required={f.required} placeholder={f.placeholder}
                  onChange={(e) => set(f.name, e.target.value)} rows={3} />
              ) : f.type === 'select' ? (
                <select value={values[f.name] as string} required={f.required} onChange={(e) => set(f.name, e.target.value)}>
                  <option value="">{f.required ? 'Choose…' : '—'}</option>
                  {f.options?.map((o) => typeof o === 'string'
                    ? <option key={o} value={o}>{label(o)}</option>
                    : <option key={o.value} value={o.value}>{o.label}</option>)}
                </select>
              ) : f.type === 'checkbox' ? (
                <>
                  <input type="checkbox" checked={values[f.name] as boolean} onChange={(e) => set(f.name, e.target.checked)} />
                  <span>{f.label}</span>
                </>
              ) : (
                <input type={f.type ?? 'text'} value={values[f.name] as string} required={f.required} placeholder={f.placeholder}
                  step={f.type === 'number' ? 'any' : undefined} onChange={(e) => set(f.name, e.target.value)} />
              )}
            </label>
          ))}
        </div>
        {error && <p className="error">{error}</p>}
        <div className="buttons">
          <button type="button" className="ghost" onClick={onClose}>Cancel</button>
          <button type="submit" disabled={busy}>{busy ? 'Saving…' : submitLabel}</button>
        </div>
      </form>
    </div>
  )
}

/** Empty strings become null and numeric strings become numbers, so inserts don't trip column types. */
export function clean(v: Values, numeric: string[] = []) {
  const out: Record<string, unknown> = {}
  for (const [k, val] of Object.entries(v)) {
    if (val === '') out[k] = null
    else if (numeric.includes(k) && typeof val === 'string') out[k] = Number(val)
    else out[k] = val
  }
  return out
}
