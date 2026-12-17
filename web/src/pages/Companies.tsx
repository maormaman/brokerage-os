import { useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { supabase } from '../lib/supabase'
import { useData } from '../lib/useData'
import { useOrg } from '../lib/session'
import { label, money, phone, rent, toE164 } from '../lib/format'
import { Empty, FormModal, Loading, PageHead, Pill } from '../components/ui'
import { Timeline } from '../components/Timeline'

const ENTITY = ['llc', 'corporation', 'partnership', 'trust', 'individual', 'government', 'nonprofit', 'reit', 'other']

export function Companies() {
  const { orgId } = useOrg()
  const nav = useNavigate()
  const [q, setQ] = useState('')
  const [adding, setAdding] = useState(false)
  const { data, error, loading, reload } = useData(() => {
    let query = supabase.from('companies').select('id, legal_name, dba_name, industry, phone, website, retail_category_code, company_contacts(count)')
      .eq('org_id', orgId).is('deleted_at', null).order('legal_name')
    if (q.trim()) query = query.or(`legal_name.ilike.%${q.trim().replace(/[,()]/g, ' ')}%,dba_name.ilike.%${q.trim().replace(/[,()]/g, ' ')}%`)
    return query
  }, [orgId, q])

  return (
    <>
      <PageHead title="Companies" sub="Tenants, landlords, ownership entities and brokerages" actions={<button onClick={() => setAdding(true)}>Add company</button>} />
      <input className="search" type="search" placeholder="Search companies" value={q} onChange={(e) => setQ(e.target.value)} />
      <Loading error={error} loading={loading && !data} />
      <div className="scroll">
        <table className="stack">
          <thead><tr><th>Company</th><th>Industry</th><th>Phone</th><th>Contacts</th></tr></thead>
          <tbody>
            {(data as any[] ?? []).map((c) => (
              <tr key={c.id} className="click" onClick={() => nav(`/companies/${c.id}`)}>
                <td><Link to={`/companies/${c.id}`}>{c.legal_name}</Link>{c.dba_name && <div className="muted small">d/b/a {c.dba_name}</div>}</td>
                <td>{c.industry || label(c.retail_category_code)}</td>
                <td>{phone(c.phone)}</td>
                <td>{c.company_contacts?.[0]?.count ?? 0}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {data && (data as any[]).length === 0 && <Empty>No companies match.</Empty>}
      {adding && (
        <FormModal title="Add company" onClose={() => setAdding(false)}
          fields={[
            { name: 'legal_name', label: 'Legal name', required: true },
            { name: 'dba_name', label: 'Doing business as', half: true },
            { name: 'industry', label: 'Industry', half: true, placeholder: 'Restaurant, fitness, bank…' },
            { name: 'entity_type', label: 'Entity type', type: 'select', options: ENTITY, half: true },
            { name: 'phone', label: 'Phone', type: 'tel', half: true },
            { name: 'website', label: 'Website', half: true },
          ]}
          onSubmit={async (v) => {
            const e164 = v.phone ? toE164(String(v.phone)) : null
            if (v.phone && !e164) return 'Enter the phone with area code.'
            const { data: c, error } = await supabase.from('companies').insert({
              org_id: orgId, legal_name: v.legal_name, dba_name: v.dba_name || null, industry: v.industry || null,
              entity_type: v.entity_type || null, phone: e164, website: v.website || null,
            }).select('id').single()
            if (error) return error.message
            reload()
            nav(`/companies/${c.id}`)
            return null
          }} />
      )}
    </>
  )
}

export function CompanyDetail() {
  const { id } = useParams()
  const { data, error, loading } = useData(async () => {
    const [c, listings, reqs, deals] = await Promise.all([
      supabase.from('companies').select('*, company_contacts(id, title, valid_to, contacts(id, full_name, job_title))').eq('id', id!).single(),
      supabase.from('listings').select('id, title, status, asking_rent, rent_basis, asking_price, transaction_type').eq('landlord_company_id', id!).is('deleted_at', null),
      supabase.from('client_requirements').select('id, title, status, min_sf, max_sf').eq('company_id', id!).is('deleted_at', null),
      supabase.from('deal_participants').select('role, deals(id, name, stage, estimated_commission)').eq('company_id', id!),
    ])
    return { data: { ...c.data, listings: listings.data ?? [], reqs: reqs.data ?? [], deals: deals.data ?? [] }, error: c.error ?? listings.error ?? reqs.error ?? deals.error }
  }, [id])

  if (!data || !data.id) return <Loading error={error} loading={loading} />
  const c: any = data
  return (
    <>
      {error && <p className="error">Some details could not load: {error}</p>}
      <PageHead title={c.legal_name} sub={[c.dba_name && `d/b/a ${c.dba_name}`, c.industry, label(c.entity_type)].filter(Boolean).join(' · ')} />
      <div className="cols">
        <section className="panel">
          <h3>People</h3>
          <ul className="list">
            {c.company_contacts.map((cc: any) => cc.contacts && (
              <li key={cc.id}><Link to={`/contacts/${cc.contacts.id}`}>{cc.contacts.full_name}</Link><span className="muted">{cc.title || cc.contacts.job_title}{cc.valid_to ? ' (former)' : ''}</span></li>
            ))}
            {c.company_contacts.length === 0 && <li className="muted">No contacts linked.</li>}
          </ul>
          <dl>
            {c.phone && <><dt>Phone</dt><dd>{phone(c.phone)}</dd></>}
            {c.website && <><dt>Website</dt><dd><a href={c.website} target="_blank" rel="noreferrer">{c.website}</a></dd></>}
          </dl>
        </section>
        <section className="panel">
          <h3>Deals</h3>
          <ul className="list">
            {c.deals.map((d: any, i: number) => d.deals && (
              <li key={i}><Link to={`/deals/${d.deals.id}`}>{d.deals.name}</Link><span className="muted">{label(d.role)} · {money(d.deals.estimated_commission)} <Pill value={d.deals.stage} /></span></li>
            ))}
            {c.deals.length === 0 && <li className="muted">None.</li>}
          </ul>
          {c.listings.length > 0 && <><h3>Listings (as landlord)</h3>
            <ul className="list">{c.listings.map((l: any) => (
              <li key={l.id}><Link to={`/listings/${l.id}`}>{l.title}</Link><span className="muted">{l.transaction_type === 'sale' ? money(l.asking_price) : rent(l.asking_rent, l.rent_basis)} <Pill value={l.status} /></span></li>
            ))}</ul></>}
          {c.reqs.length > 0 && <><h3>Tenant requirements</h3>
            <ul className="list">{c.reqs.map((r: any) => (
              <li key={r.id}><Link to={`/requirements/${r.id}`}>{r.title}</Link><Pill value={r.status} /></li>
            ))}</ul></>}
        </section>
      </div>
      <Timeline target="company_id" id={c.id} />
    </>
  )
}
