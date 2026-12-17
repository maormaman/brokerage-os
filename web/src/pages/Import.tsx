import { useMemo, useState } from 'react'
import { Link } from 'react-router-dom'
import { supabase } from '../lib/supabase'
import { useData } from '../lib/useData'
import { useOrg } from '../lib/session'
import { readTextFile } from '../lib/csv'
import { cleanRows, guessRole, nameKey, type ImportRow } from '../lib/outlook'
import { phone } from '../lib/format'
import { PageHead } from '../components/ui'

type Decision = { include: boolean; role: string; match: null | { kind: 'email' | 'name' | 'company'; id: string; name: string } }
type Result = { contacts: number; companies: number; skipped: number; failures: string[] }

const IMPORT_TAG = 'Outlook import'

const plural = (n: number, one: string, many: string) => `${n} ${n === 1 ? one : many}`
function importLabel(rows: ImportRow[]) {
  const people = rows.filter((r) => r.first_name || r.last_name).length
  const companies = rows.length - people
  return `Import ${[people ? plural(people, 'person', 'people') : '', companies ? plural(companies, 'company', 'companies') : ''].filter(Boolean).join(' and ') || 'nothing'}`
}

async function insertChunked(table: string, rows: Record<string, unknown>[], failures: string[], describe: (r: any) => string) {
  for (let i = 0; i < rows.length; i += 400) {
    const chunk = rows.slice(i, i + 400)
    const { error } = await supabase.from(table).insert(chunk)
    if (!error) continue
    // Retry one by one so a single bad row doesn't sink the batch.
    for (const r of chunk) {
      const { error: e } = await supabase.from(table).insert(r)
      if (e) failures.push(`${describe(r)}: ${e.message}`)
    }
  }
}

export function Import() {
  const { orgId } = useOrg()
  const [fileName, setFileName] = useState('')
  const [pasted, setPasted] = useState('')
  const [parsed, setParsed] = useState<ReturnType<typeof cleanRows> | null>(null)
  const [decisions, setDecisions] = useState<Record<string, Decision>>({})
  const [filter, setFilter] = useState<'all' | 'new' | 'dupes' | 'warn'>('all')
  const [bulkRole, setBulkRole] = useState('')
  const [busy, setBusy] = useState<string | null>(null)
  const [result, setResult] = useState<Result | null>(null)
  const [error, setError] = useState<string | null>(null)

  const { data: roles } = useData(() => supabase.from('contact_role_types').select('code, label').order('sort'), [])

  async function load(text: string, name: string) {
    setError(null)
    setResult(null)
    setBusy('Reading the file…')
    const p = cleanRows(text)
    if (p.rows.length === 0) { setBusy(null); setError('No contacts found. Is this the CSV file Outlook exported?'); return }
    if (!p.mapped.includes('email') && !p.mapped.includes('first') && !p.mapped.includes('full')) {
      setBusy(null); setError('This file has no name or email columns that look like an Outlook export.'); return
    }
    setBusy('Checking for contacts already in the CRM…')
    const [emails, contacts, companies] = await Promise.all([
      supabase.from('contact_emails').select('email, contact_id, contacts(full_name)').eq('org_id', orgId),
      supabase.from('contacts').select('id, full_name').eq('org_id', orgId).is('deleted_at', null),
      supabase.from('companies').select('id, legal_name').eq('org_id', orgId).is('deleted_at', null),
    ])
    const byCompany = new Map((companies.data ?? []).map((c: any) => [String(c.legal_name).toLowerCase().trim(), { id: c.id, name: c.legal_name }]))
    const byEmail = new Map((emails.data ?? []).map((e: any) => [String(e.email).toLowerCase(), { id: e.contact_id, name: e.contacts?.full_name ?? '' }]))
    const byName = new Map((contacts.data ?? []).map((c: any) => [nameKey({ first_name: c.full_name ?? '', last_name: '' }), { id: c.id, name: c.full_name }]))
    const d: Record<string, Decision> = {}
    for (const r of p.rows) {
      const em = r.emails.map((e) => byEmail.get(e)).find(Boolean)
      const person = !!(r.first_name || r.last_name)
      const nm = !em && person ? byName.get(nameKey(r)) : undefined
      const co = !person ? byCompany.get(r.company.toLowerCase()) : undefined
      d[r.key] = {
        include: !em && !nm && !co,
        role: guessRole(r),
        match: em ? { kind: 'email', ...em } : nm ? { kind: 'name', ...nm } : co ? { kind: 'company', ...co } : null,
      }
    }
    setParsed(p)
    setDecisions(d)
    setFileName(name)
    setBusy(null)
  }

  const rows = parsed?.rows ?? []
  const shown = useMemo(() => rows.filter((r) => {
    const d = decisions[r.key]
    if (filter === 'new') return !d?.match
    if (filter === 'dupes') return !!d?.match || r.mergedLines.length > 0
    if (filter === 'warn') return r.warnings.length > 0
    return true
  }), [rows, decisions, filter])
  const chosen = rows.filter((r) => decisions[r.key]?.include)
  const set = (key: string, patch: Partial<Decision>) => setDecisions((s) => ({ ...s, [key]: { ...s[key], ...patch } }))

  async function runImport() {
    setBusy('Importing…')
    setError(null)
    const failures: string[] = []
    try {
      // Companies: reuse ones already in the CRM by name, create the rest.
      const { data: existing } = await supabase.from('companies').select('id, legal_name').eq('org_id', orgId).is('deleted_at', null)
      const companyId = new Map((existing ?? []).map((c) => [c.legal_name.toLowerCase().trim(), c.id]))
      const newCompanies: Record<string, unknown>[] = []
      for (const r of chosen) {
        const k = r.company.toLowerCase()
        if (r.company && !companyId.has(k)) {
          const id = crypto.randomUUID()
          companyId.set(k, id)
          const companyOnly = !r.first_name && !r.last_name
          newCompanies.push({ id, org_id: orgId, legal_name: r.company, phone: companyOnly ? r.phones[0]?.e164 ?? null : null, website: companyOnly ? r.website || null : null })
        }
      }
      setBusy(`Creating ${newCompanies.length} companies…`)
      await insertChunked('companies', newCompanies, failures, (c) => `Company ${c.legal_name}`)

      // Tags: one for the import plus one per Outlook category.
      const tagNames = [IMPORT_TAG, ...new Set(chosen.flatMap((r) => r.categories))]
      const { data: tagRows } = await supabase.from('tags').select('id, name').eq('org_id', orgId)
      const tagId = new Map((tagRows ?? []).map((t) => [t.name.toLowerCase(), t.id]))
      const newTags = tagNames.filter((n) => !tagId.has(n.toLowerCase())).map((name) => {
        const id = crypto.randomUUID()
        tagId.set(name.toLowerCase(), id)
        return { id, org_id: orgId, name }
      })
      await insertChunked('tags', newTags, failures, (t) => `Tag ${t.name}`)

      const contacts: Record<string, unknown>[] = []
      const addresses: Record<string, unknown>[] = []
      const emails: Record<string, unknown>[] = []
      const phones: Record<string, unknown>[] = []
      const links: Record<string, unknown>[] = []
      const roleRows: Record<string, unknown>[] = []
      const tagLinks: Record<string, unknown>[] = []
      const notes: { note: Record<string, unknown>; link: Record<string, unknown> }[] = []
      for (const r of chosen) {
        if (!r.first_name && !r.last_name) continue // company-only entry: the company was created above
        const id = crypto.randomUUID()
        const d = decisions[r.key]
        let address_id: string | null = null
        if (r.address) {
          address_id = crypto.randomUUID()
          addresses.push({ id: address_id, org_id: orgId, line1: r.address.line1, city: r.address.city || null, state: r.address.state || null, postal_code: r.address.postal_code || null, country: 'US' })
        }
        const cid = r.company ? companyId.get(r.company.toLowerCase()) : null
        contacts.push({
          id, org_id: orgId, first_name: r.first_name || null, last_name: r.last_name || null, job_title: r.job_title || null,
          website: r.website || null, address_id,
        })
        r.emails.forEach((email, i) => emails.push({ org_id: orgId, contact_id: id, email, is_primary: i === 0 }))
        r.phones.forEach((p, i) => phones.push({ org_id: orgId, contact_id: id, e164: p.e164, label: p.label, is_primary: i === 0 }))
        if (cid) links.push({ org_id: orgId, contact_id: id, company_id: cid, title: r.job_title || null, is_primary: true })
        if (d.role) roleRows.push({ org_id: orgId, contact_id: id, role_code: d.role, company_id: cid ?? null })
        for (const t of [IMPORT_TAG, ...r.categories]) tagLinks.push({ org_id: orgId, contact_id: id, tag_id: tagId.get(t.toLowerCase()) })
        if (r.notes) {
          const nid = crypto.randomUUID()
          notes.push({ note: { id: nid, org_id: orgId, body: `From Outlook:\n${r.notes}` }, link: { org_id: orgId, note_id: nid, contact_id: id } })
        }
      }
      const who = new Map(contacts.map((c: any) => [c.id, [c.first_name, c.last_name].filter(Boolean).join(' ')]))
      setBusy(`Saving ${contacts.length} contacts…`)
      await insertChunked('addresses', addresses, failures, (a) => `Address ${a.line1}`)
      const before = failures.length
      await insertChunked('contacts', contacts, failures, (c) => `Contact ${who.get(c.id)}`)
      const failedContacts = failures.length - before
      setBusy('Saving emails, phones, companies and roles…')
      await insertChunked('contact_emails', emails, failures, (e) => `Email ${e.email} (${who.get(e.contact_id)})`)
      await insertChunked('contact_phones', phones, failures, (p) => `Phone ${phone(p.e164)} (${who.get(p.contact_id)})`)
      await insertChunked('company_contacts', links, failures, (l) => `Company link for ${who.get(l.contact_id)}`)
      await insertChunked('contact_roles', roleRows, failures, (l) => `Role for ${who.get(l.contact_id)}`)
      await insertChunked('contact_tags', tagLinks, failures, (l) => `Tag for ${who.get(l.contact_id)}`)
      await insertChunked('notes', notes.map((n) => n.note), failures, () => 'Note')
      await insertChunked('note_links', notes.map((n) => n.link), failures, (l) => `Note for ${who.get(l.contact_id)}`)
      setResult({ contacts: contacts.length - failedContacts, companies: newCompanies.length, skipped: rows.length - chosen.length, failures })
      setParsed(null)
      setPasted('')
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e))
    }
    setBusy(null)
  }

  return (
    <>
      <PageHead title="Import from Outlook" sub="Bring in your Outlook contacts. Duplicates are caught before anything is saved." />
      {result && (
        <section className="panel">
          <h3>Import finished</h3>
          <p><strong>{result.contacts}</strong> contacts and <strong>{result.companies}</strong> new companies were added, all tagged “{IMPORT_TAG}”. {result.skipped} {result.skipped === 1 ? 'row was' : 'rows were'} left out.</p>
          {result.failures.length > 0 && <>
            <p className="error">{result.failures.length} items could not be saved:</p>
            <ul className="small">{result.failures.slice(0, 50).map((f, i) => <li key={i}>{f}</li>)}</ul>
          </>}
          <p><Link to="/contacts">Go to contacts</Link></p>
        </section>
      )}
      {!parsed && (
        <div className="cols">
          <section className="panel">
            <h3>1. Export from Outlook</h3>
            <p className="small"><strong>New Outlook for Windows, or Outlook on the web:</strong> select People in the left bar › Export contacts (top ribbon) › under “Contacts from this folder” pick All contacts › Export. The .csv lands in your Downloads folder.</p>
            <p className="small"><strong>Classic Outlook for Windows:</strong> File › Open &amp; Export › Import/Export › Export to a file › Comma Separated Values › pick the Contacts folder under your account › Browse to save it › Finish.</p>
            <p className="small"><strong>Outlook for Mac:</strong> it has no CSV export. Use Outlook on the web (outlook.office.com) with the same account and follow the step above.</p>
            <p className="small muted">Check your brokerage's policy on copying client contacts before you import.</p>
          </section>
          <section className="panel">
            <h3>2. Choose the file</h3>
            <input type="file" accept=".csv,text/csv" aria-label="Outlook CSV file"
              onChange={async (e) => { const f = e.target.files?.[0]; if (f) load(await readTextFile(f), f.name) }} />
            <p className="small muted">Or paste the file's contents:</p>
            <textarea rows={5} value={pasted} onChange={(e) => setPasted(e.target.value)} placeholder='"First Name","Last Name","E-mail Address",…' aria-label="Pasted CSV" />
            <button className="small" disabled={!pasted.trim() || !!busy} onClick={() => load(pasted, 'pasted text')}>Read pasted contacts</button>
            {busy && <p className="muted">{busy}</p>}
            {error && <p className="error">{error}</p>}
          </section>
        </div>
      )}
      {parsed && (
        <>
          <div className="stats">
            <div className="stat"><div className="k">Rows in {fileName}</div><div className="v sm">{parsed.total}</div></div>
            <div className="stat"><div className="k">People after merging repeats</div><div className="v sm">{rows.length}</div><div className="note">{rows.reduce((s, r) => s + r.mergedLines.length, 0)} repeated rows merged</div></div>
            <div className="stat"><div className="k">Already in the CRM</div><div className="v sm">{rows.filter((r) => decisions[r.key]?.match).length}</div><div className="note">left out unless you tick them</div></div>
            <div className="stat"><div className="k">Will be imported</div><div className="v sm">{chosen.length}</div></div>
          </div>
          <div className="importbar">
            <div className="tabs">
              {([['all', 'All'], ['new', 'New'], ['dupes', 'Duplicates'], ['warn', 'With warnings']] as const).map(([k, t]) => (
                <button key={k} className={filter === k ? 'on' : ''} onClick={() => setFilter(k)}>{t}</button>
              ))}
            </div>
            <div className="bulk">
              <select value={bulkRole} onChange={(e) => setBulkRole(e.target.value)} aria-label="Role for shown rows">
                <option value="">Set a role for the rows shown…</option>
                {(roles ?? []).map((r: any) => <option key={r.code} value={r.code}>{r.label}</option>)}
              </select>
              <button className="small ghost" disabled={!bulkRole} onClick={() => setDecisions((s) => {
                const n = { ...s }
                for (const r of shown) n[r.key] = { ...n[r.key], role: bulkRole }
                return n
              })}>Apply</button>
              <button className="small ghost" onClick={() => setDecisions((s) => {
                const n = { ...s }
                const all = shown.every((r) => s[r.key].include)
                for (const r of shown) n[r.key] = { ...n[r.key], include: !all }
                return n
              })}>Tick or untick shown</button>
            </div>
          </div>
          <div className="scroll">
            <table className="stack import">
              <thead><tr><th>Import</th><th>Name</th><th>Company</th><th>Email and phone</th><th>Role</th><th>Check</th></tr></thead>
              <tbody>
                {shown.slice(0, 500).map((r: ImportRow) => {
                  const d = decisions[r.key]
                  return (
                    <tr key={r.key} className={d.include ? '' : 'off'}>
                      <td><input type="checkbox" checked={d.include} onChange={(e) => set(r.key, { include: e.target.checked })} aria-label={`Import ${r.first_name} ${r.last_name}`} /></td>
                      <td><strong>{[r.first_name, r.last_name].filter(Boolean).join(' ') || r.company}</strong><div className="muted small">{r.job_title}</div></td>
                      <td>{r.company}</td>
                      <td className="small">{r.emails.join(', ')}{r.phones.length > 0 && <div className="muted">{r.phones.map((p) => phone(p.e164)).join(', ')}</div>}</td>
                      <td>
                        <select value={d.role} onChange={(e) => set(r.key, { role: e.target.value })} aria-label="Role">
                          <option value="">No role</option>
                          {(roles ?? []).map((x: any) => <option key={x.code} value={x.code}>{x.label}</option>)}
                        </select>
                        {r.categories.length > 0 && <div className="muted small">Outlook: {r.categories.join(', ')}</div>}
                      </td>
                      <td className="small">
                        {d.match && <div className="error">{d.match.kind === 'email' ? 'Already in CRM' : d.match.kind === 'company' ? 'Company already in CRM' : 'Same name in CRM'}: <Link to={`/${d.match.kind === 'company' ? 'companies' : 'contacts'}/${d.match.id}`}>{d.match.name}</Link></div>}
                        {r.mergedLines.length > 0 && <div className="muted">Merged with rows {r.mergedLines.join(', ')}</div>}
                        {r.warnings.map((w, i) => <div key={i} className="muted">{w}</div>)}
                        {!r.first_name && !r.last_name && <div className="muted">Company only, no person</div>}
                        {!d.match && r.mergedLines.length === 0 && r.warnings.length === 0 && (r.first_name || r.last_name) && <span className="ok">New</span>}
                      </td>
                    </tr>
                  )
                })}
              </tbody>
            </table>
          </div>
          {shown.length > 500 && <p className="muted small">Showing the first 500 of {shown.length}. All ticked rows are imported.</p>}
          <div className="importgo">
            <button className="ghost" disabled={!!busy} onClick={() => { setParsed(null); setPasted('') }}>Start over</button>
            <button disabled={!!busy || chosen.length === 0} onClick={runImport}>{busy ?? importLabel(chosen)}</button>
          </div>
          {error && <p className="error">{error}</p>}
        </>
      )}
    </>
  )
}
