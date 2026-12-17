import { Fragment, useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { supabase } from '../lib/supabase'
import { useData } from '../lib/useData'
import { useOrg } from '../lib/session'
import { date, label, phone, toE164 } from '../lib/format'
import { Empty, FormModal, Loading, PageHead, Pill } from '../components/ui'
import { Timeline } from '../components/Timeline'

export function Contacts() {
  const { orgId } = useOrg()
  const nav = useNavigate()
  const [q, setQ] = useState('')
  const [adding, setAdding] = useState(false)
  const { data, error, loading, reload } = useData(
    () => supabase.rpc('search_contacts', { p_org: orgId, p_query: q.trim() || null, p_limit: 200 }),
    [orgId, q],
  )
  const { data: companies } = useData(() => supabase.from('companies').select('id, legal_name').eq('org_id', orgId).order('legal_name'), [orgId])

  return (
    <>
      <PageHead title="Contacts" sub="Landlords, tenants, owners, brokers and everyone else you work with"
        actions={<><Link className="button ghostlink" to="/import">Import from Outlook</Link><button onClick={() => setAdding(true)}>Add contact</button></>} />
      <input className="search" type="search" placeholder="Search by name, email, phone or company" value={q} onChange={(e) => setQ(e.target.value)} />
      <Loading error={error} loading={loading && !data} />
      <div className="scroll">
        <table className="stack">
          <thead><tr><th>Name</th><th>Company</th><th>Email</th><th>Phone</th><th>Next follow-up</th></tr></thead>
          <tbody>
            {(data as any[] ?? []).map((c) => (
              <tr key={c.contact_id} onClick={() => nav(`/contacts/${c.contact_id}`)} className="click">
                <td><Link to={`/contacts/${c.contact_id}`}>{c.full_name}</Link><div className="muted small">{c.job_title}</div></td>
                <td>{c.companies}</td>
                <td>{c.primary_email}</td>
                <td>{phone(c.primary_phone)}</td>
                <td>{date(c.next_follow_up_at)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {data && (data as any[]).length === 0 && <Empty>No contacts match.</Empty>}
      {adding && (
        <FormModal title="Add contact" onClose={() => setAdding(false)}
          fields={[
            { name: 'first_name', label: 'First name', half: true },
            { name: 'last_name', label: 'Last name', half: true },
            { name: 'job_title', label: 'Title', half: true },
            { name: 'company_id', label: 'Company', type: 'select', half: true, options: (companies ?? []).map((c: any) => ({ value: c.id, label: c.legal_name })) },
            { name: 'email', label: 'Email', type: 'email', half: true },
            { name: 'phone', label: 'Phone', type: 'tel', half: true, placeholder: '(212) 555-0100' },
            { name: 'next_follow_up_at', label: 'Next follow-up', type: 'date', half: true },
          ]}
          onSubmit={async (v) => {
            if (!String(v.first_name).trim() && !String(v.last_name).trim()) return 'Enter a first or last name.'
            const e164 = v.phone ? toE164(String(v.phone)) : null
            if (v.phone && !e164) return 'Enter the phone with area code, like (212) 555-0100.'
            const { data: c, error } = await supabase.from('contacts').insert({
              org_id: orgId, first_name: v.first_name || null, last_name: v.last_name || null, job_title: v.job_title || null,
              next_follow_up_at: v.next_follow_up_at || null,
            }).select('id').single()
            if (error) return error.message
            const extra = await Promise.all([
              v.email ? supabase.from('contact_emails').insert({ org_id: orgId, contact_id: c.id, email: v.email, is_primary: true }) : null,
              e164 ? supabase.from('contact_phones').insert({ org_id: orgId, contact_id: c.id, e164, is_primary: true }) : null,
              v.company_id ? supabase.from('company_contacts').insert({ org_id: orgId, contact_id: c.id, company_id: v.company_id, title: v.job_title || null, is_primary: true }) : null,
            ])
            const err = extra.find((r) => r?.error)?.error
            reload()
            if (err) return `Saved the contact, but: ${err.message}`
            nav(`/contacts/${c.id}`)
            return null
          }} />
      )}
    </>
  )
}

export function ContactDetail() {
  const { id } = useParams()
  const { orgId } = useOrg()
  const [editing, setEditing] = useState(false)
  const { data, error, loading, reload } = useData(async () => {
    const r = await supabase.from('contacts').select(`*,
      contact_emails(id, email, label, is_primary), contact_phones(id, e164, label, is_primary),
      company_contacts(id, title, valid_to, companies(id, legal_name)),
      contact_roles(role_code, valid_to),
      deal_participants(role, side, deals(id, name, stage)),
      client_requirements(id, title, status)`).eq('id', id!).single()
    return r
  }, [id])

  if (!data) return <Loading error={error} loading={loading} />
  const c: any = data
  return (
    <>
      <PageHead title={c.full_name} sub={[c.job_title, ...(c.company_contacts ?? []).filter((x: any) => !x.valid_to).map((x: any) => x.companies?.legal_name)].filter(Boolean).join(' · ')}
        actions={<button className="ghost" onClick={() => setEditing(true)}>Edit</button>} />
      {c.do_not_contact && <p className="error">Do not contact.</p>}
      <div className="cols">
        <section className="panel">
          <h3>Details</h3>
          <dl>
            {c.contact_emails.map((e: any) => <Fragment key={e.id}><dt>Email ({e.label})</dt><dd><a href={`mailto:${e.email}`}>{e.email}</a></dd></Fragment>)}
            {c.contact_phones.map((p: any) => <Fragment key={p.id}><dt>Phone ({p.label})</dt><dd><a href={`tel:${p.e164}`}>{phone(p.e164)}</a></dd></Fragment>)}
            {c.contact_roles?.filter((r: any) => !r.valid_to).length > 0 && <><dt>Roles</dt><dd>{c.contact_roles.filter((r: any) => !r.valid_to).map((r: any) => label(r.role_code)).join(', ')}</dd></>}
            <dt>Last contacted</dt><dd>{date(c.last_contacted_at) || '—'}</dd>
            <dt>Next follow-up</dt><dd>{date(c.next_follow_up_at) || '—'}</dd>
            {c.relationship_strength && <><dt>Relationship</dt><dd>{'●'.repeat(c.relationship_strength)}{'○'.repeat(5 - c.relationship_strength)}</dd></>}
          </dl>
        </section>
        <section className="panel">
          <h3>Companies</h3>
          <ul className="list">
            {c.company_contacts.map((cc: any) => (
              <li key={cc.id}><Link to={`/companies/${cc.companies?.id}`}>{cc.companies?.legal_name}</Link><span className="muted">{cc.title}{cc.valid_to ? ' (former)' : ''}</span></li>
            ))}
            {c.company_contacts.length === 0 && <li className="muted">None linked.</li>}
          </ul>
          <h3>Deals</h3>
          <ul className="list">
            {c.deal_participants.map((d: any, i: number) => d.deals && (
              <li key={i}><Link to={`/deals/${d.deals.id}`}>{d.deals.name}</Link><span className="muted">{label(d.role)} · <Pill value={d.deals.stage} /></span></li>
            ))}
            {c.deal_participants.length === 0 && <li className="muted">None.</li>}
          </ul>
          {c.client_requirements.length > 0 && <>
            <h3>Requirements</h3>
            <ul className="list">
              {c.client_requirements.map((r: any) => <li key={r.id}><Link to={`/requirements/${r.id}`}>{r.title}</Link><Pill value={r.status} /></li>)}
            </ul>
          </>}
        </section>
      </div>
      <Timeline target="contact_id" id={c.id} />
      {editing && (
        <FormModal title="Edit contact" onClose={() => setEditing(false)}
          fields={[
            { name: 'first_name', label: 'First name', half: true, initial: c.first_name ?? '' },
            { name: 'last_name', label: 'Last name', half: true, initial: c.last_name ?? '' },
            { name: 'job_title', label: 'Title', initial: c.job_title ?? '' },
            { name: 'next_follow_up_at', label: 'Next follow-up', type: 'date', half: true, initial: c.next_follow_up_at?.slice(0, 10) ?? '' },
            { name: 'relationship_strength', label: 'Relationship (1 to 5)', type: 'select', half: true, options: ['1', '2', '3', '4', '5'], initial: c.relationship_strength ? String(c.relationship_strength) : '' },
            { name: 'do_not_contact', label: 'Do not contact', type: 'checkbox', initial: !!c.do_not_contact },
          ]}
          onSubmit={async (v) => {
            const { error } = await supabase.from('contacts').update({
              first_name: v.first_name || null, last_name: v.last_name || null, job_title: v.job_title || null,
              next_follow_up_at: v.next_follow_up_at || null,
              relationship_strength: v.relationship_strength ? Number(v.relationship_strength) : null,
              do_not_contact: v.do_not_contact,
            }).eq('id', c.id).eq('org_id', orgId)
            if (error) return error.message
            reload()
            return null
          }} />
      )}
    </>
  )
}
