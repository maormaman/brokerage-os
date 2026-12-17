import { useState } from 'react'
import { supabase } from '../lib/supabase'
import { useData } from '../lib/useData'
import { useOrg } from '../lib/session'
import { date, label, ENUMS } from '../lib/format'

type Target = 'contact_id' | 'company_id' | 'property_id' | 'listing_id' | 'requirement_id' | 'deal_id'

/** Notes and logged activities attached to one record through note_links and activity_links. */
export function Timeline({ target, id }: { target: Target; id: string }) {
  const { orgId } = useOrg()
  const { data, reload, error } = useData(async () => {
    const [n, a] = await Promise.all([
      supabase.from('note_links').select('notes(id, body, created_at, pinned)').eq(target, id),
      supabase.from('activity_links').select('activities(id, activity_type, subject, body, outcome, occurred_at)').eq(target, id),
    ])
    const items = [
      ...(n.data ?? []).flatMap((r: any) => r.notes ? [{ kind: 'note', id: r.notes.id, at: r.notes.created_at, title: 'Note', body: r.notes.body }] : []),
      ...(a.data ?? []).flatMap((r: any) => r.activities ? [{
        kind: r.activities.activity_type, id: r.activities.id, at: r.activities.occurred_at,
        title: [label(r.activities.activity_type), r.activities.subject].filter(Boolean).join(': '),
        body: [r.activities.body, r.activities.outcome && `Outcome: ${r.activities.outcome}`].filter(Boolean).join('\n'),
      }] : []),
    ].sort((x, y) => (y.at ?? '').localeCompare(x.at ?? ''))
    return { data: items, error: n.error ?? a.error }
  }, [target, id])

  const [kind, setKind] = useState('note')
  const [subject, setSubject] = useState('')
  const [body, setBody] = useState('')
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState<string | null>(null)

  async function add(e: React.FormEvent) {
    e.preventDefault()
    if (!body.trim() && !subject.trim()) return
    setBusy(true)
    setErr(null)
    let error
    if (kind === 'note') {
      const r = await supabase.from('notes').insert({ org_id: orgId, body: body.trim() }).select('id').single()
      error = r.error ?? (await supabase.from('note_links').insert({ org_id: orgId, note_id: r.data!.id, [target]: id })).error
    } else {
      const r = await supabase.from('activities')
        .insert({ org_id: orgId, activity_type: kind, subject: subject.trim() || null, body: body.trim() || null, occurred_at: new Date().toISOString() })
        .select('id').single()
      error = r.error ?? (await supabase.from('activity_links').insert({ org_id: orgId, activity_id: r.data!.id, [target]: id })).error
    }
    setBusy(false)
    if (error) setErr(error.message)
    else { setBody(''); setSubject(''); reload() }
  }

  return (
    <section className="panel">
      <h3>Notes and activity</h3>
      <form className="logform" onSubmit={add}>
        <div className="row">
          <select value={kind} onChange={(e) => setKind(e.target.value)} aria-label="Type">
            {ENUMS.activity_type.map((t) => <option key={t} value={t}>{t === 'note' ? 'Note' : `Log ${label(t).toLowerCase()}`}</option>)}
          </select>
          {kind !== 'note' && <input placeholder="Subject" value={subject} onChange={(e) => setSubject(e.target.value)} />}
        </div>
        <textarea placeholder={kind === 'note' ? 'Write a note…' : 'What happened?'} value={body} onChange={(e) => setBody(e.target.value)} rows={2} />
        <button disabled={busy}>{busy ? 'Saving…' : 'Add'}</button>
        {err && <p className="error">{err}</p>}
      </form>
      {error && <p className="error">{error}</p>}
      <ul className="timeline">
        {(data ?? []).map((i) => (
          <li key={i.kind + i.id}>
            <div className="when">{date(i.at)}</div>
            <div><strong>{i.title}</strong>{i.body && <p>{i.body}</p>}</div>
          </li>
        ))}
        {data && data.length === 0 && <li className="muted">Nothing logged yet.</li>}
      </ul>
    </section>
  )
}
