import { useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { supabase } from '../lib/supabase'
import { useData } from '../lib/useData'
import { useOrg } from '../lib/session'
import { date, ENUMS, label, money, num, rent, sf } from '../lib/format'
import { Empty, FormModal, Loading, PageHead, Pill } from '../components/ui'
import { StatusControl } from '../components/StatusControl'
import { Timeline } from '../components/Timeline'

const sizeRange = (min?: number | null, max?: number | null) =>
  min && max ? `${num(min)} to ${num(max)} SF` : min ? `${num(min)}+ SF` : max ? `up to ${num(max)} SF` : ''

export function Requirements() {
  const { orgId } = useOrg()
  const nav = useNavigate()
  const [show, setShow] = useState<'open' | 'all'>('open')
  const [adding, setAdding] = useState(false)
  const { data, error, loading, reload } = useData(() => supabase.from('client_requirements')
    .select('id, title, status, transaction_type, business_concept, min_sf, max_sf, max_rent, rent_basis, max_purchase_price, target_open_on, companies(id, legal_name), contacts(id, full_name), requirement_locations(markets(name), submarkets(name))')
    .eq('org_id', orgId).is('deleted_at', null).order('updated_at', { ascending: false }), [orgId])
  const { data: lookups } = useData(async () => {
    const [c, p, m, s, r] = await Promise.all([
      supabase.from('companies').select('id, legal_name').eq('org_id', orgId).is('deleted_at', null).order('legal_name'),
      supabase.from('contacts').select('id, full_name').eq('org_id', orgId).is('deleted_at', null).order('last_name'),
      supabase.from('markets').select('id, name').eq('org_id', orgId).order('name'),
      supabase.from('submarkets').select('id, name, market_id').eq('org_id', orgId).order('name'),
      supabase.from('retail_categories').select('code, label').order('sort'),
    ])
    return { data: { companies: c.data ?? [], contacts: p.data ?? [], markets: m.data ?? [], submarkets: s.data ?? [], cats: r.data ?? [] }, error: c.error }
  }, [orgId])

  const rows = ((data as any[]) ?? []).filter((r) => show === 'all' || !['fulfilled', 'closed'].includes(r.status))
  return (
    <>
      <PageHead title="Tenant requirements" sub="What your tenant and buyer clients are looking for" actions={<button onClick={() => setAdding(true)}>Add requirement</button>} />
      <div className="tabs">
        <button className={show === 'open' ? 'on' : ''} onClick={() => setShow('open')}>Open</button>
        <button className={show === 'all' ? 'on' : ''} onClick={() => setShow('all')}>All</button>
      </div>
      <Loading error={error} loading={loading && !data} />
      <div className="scroll">
        <table className="stack">
          <thead><tr><th>Requirement</th><th>Client</th><th>Size</th><th>Budget</th><th>Where</th><th>Status</th></tr></thead>
          <tbody>
            {rows.map((r) => (
              <tr key={r.id} className="click" onClick={() => nav(`/requirements/${r.id}`)}>
                <td><Link to={`/requirements/${r.id}`}>{r.title}</Link><div className="muted small">{r.business_concept}</div></td>
                <td>{r.companies?.legal_name ?? r.contacts?.full_name}</td>
                <td>{sizeRange(r.min_sf, r.max_sf)}</td>
                <td>{r.transaction_type === 'purchase' ? money(r.max_purchase_price) : rent(r.max_rent, r.rent_basis)}</td>
                <td className="small">{r.requirement_locations?.map((l: any) => l.submarkets?.name ?? l.markets?.name).filter(Boolean).join(', ')}</td>
                <td><Pill value={r.status} /></td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {data && rows.length === 0 && <Empty>No requirements.</Empty>}
      {adding && lookups && (
        <FormModal title="Add tenant requirement" onClose={() => setAdding(false)}
          fields={[
            { name: 'title', label: 'Title', required: true, placeholder: 'Fast-casual concept, 2,000 SF, Williamsburg' },
            { name: 'company_id', label: 'Client company', type: 'select', half: true, options: lookups.companies.map((c: any) => ({ value: c.id, label: c.legal_name })) },
            { name: 'contact_id', label: 'Client contact', type: 'select', half: true, options: lookups.contacts.map((c: any) => ({ value: c.id, label: c.full_name })) },
            { name: 'business_concept', label: 'Concept / use', half: true },
            { name: 'retail_category_code', label: 'Category', type: 'select', half: true, options: lookups.cats.map((c: any) => ({ value: c.code, label: c.label })) },
            { name: 'transaction_type', label: 'Wants to', type: 'select', half: true, options: ENUMS.requirement_transaction, initial: 'lease' },
            { name: 'target_open_on', label: 'Target opening', type: 'date', half: true },
            { name: 'min_sf', label: 'Min SF', type: 'number', half: true },
            { name: 'max_sf', label: 'Max SF', type: 'number', half: true },
            { name: 'max_rent', label: 'Max rent', type: 'number', half: true },
            { name: 'rent_basis', label: 'Rent basis', type: 'select', half: true, options: ENUMS.rent_basis, initial: 'per_sf_year' },
            { name: 'market_id', label: 'Borough', type: 'select', half: true, options: lookups.markets.map((m: any) => ({ value: m.id, label: m.name })) },
            { name: 'submarket_id', label: 'Neighborhood', type: 'select', half: true, options: lookups.submarkets.map((s: any) => ({ value: s.id, label: s.name })) },
            { name: 'needs_restaurant_ready', label: 'Needs restaurant-ready space', type: 'checkbox' },
            { name: 'needs_venting', label: 'Needs venting', type: 'checkbox' },
          ]}
          onSubmit={async (v) => {
            if (!v.company_id && !v.contact_id) return 'Pick a client company or contact.'
            const n = (k: string) => (v[k] ? Number(v[k]) : null)
            const { data: r, error } = await supabase.from('client_requirements').insert({
              org_id: orgId, title: v.title, company_id: v.company_id || null, contact_id: v.contact_id || null,
              business_concept: v.business_concept || null, retail_category_code: v.retail_category_code || null,
              transaction_type: v.transaction_type || 'lease', target_open_on: v.target_open_on || null,
              min_sf: n('min_sf'), max_sf: n('max_sf'), max_rent: n('max_rent'), rent_basis: v.max_rent ? v.rent_basis || null : null,
              needs_restaurant_ready: v.needs_restaurant_ready, needs_venting: v.needs_venting, status: 'active',
            }).select('id').single()
            if (error) return error.message
            if (v.market_id || v.submarket_id) {
              const market = v.market_id || lookups.submarkets.find((s: any) => s.id === v.submarket_id)?.market_id
              const { error: e2 } = await supabase.from('requirement_locations').insert({ org_id: orgId, requirement_id: r.id, market_id: market || null, submarket_id: v.submarket_id || null })
              if (e2) return `Saved, but the location failed: ${e2.message}`
            }
            reload()
            nav(`/requirements/${r.id}`)
            return null
          }} />
      )}
    </>
  )
}

export function RequirementDetail() {
  const { id } = useParams()
  const { orgId } = useOrg()
  const { data, error, loading, reload } = useData(async () => {
    const r = await supabase.from('client_requirements')
      .select('*, companies(id, legal_name), contacts(id, full_name), requirement_locations(id, is_hard, markets(name), submarkets(id, name)), deals(id, name, stage, estimated_commission)')
      .eq('id', id!).single()
    if (r.error) return r
    const q: any = r.data
    const spaces = await supabase.rpc('search_available_spaces', {
      p_org: orgId, p_min_sf: q.min_sf ? q.min_sf * 0.85 : null, p_max_sf: q.max_sf ? q.max_sf * 1.15 : null,
      p_restaurant: q.needs_restaurant_ready ? true : null, p_limit: 25,
    })
    return { data: { ...q, matches: spaces.data ?? [] }, error: null }
  }, [id, orgId])

  if (!data) return <Loading error={error} loading={loading} />
  const r: any = data
  return (
    <>
      <PageHead title={r.title}
        sub={<>{r.companies ? <Link to={`/companies/${r.companies.id}`}>{r.companies.legal_name}</Link> : null}{r.companies && r.contacts ? ' · ' : ''}{r.contacts ? <Link to={`/contacts/${r.contacts.id}`}>{r.contacts.full_name}</Link> : null}</>}
        actions={<StatusControl entity="requirement" id={r.id} value={r.status} options={ENUMS.requirement_status} onChanged={reload} />} />
      <div className="stats">
        <div className="stat"><div className="k">Size</div><div className="v sm">{sizeRange(r.min_sf, r.max_sf) || '—'}</div></div>
        <div className="stat"><div className="k">Budget</div><div className="v sm">{r.transaction_type === 'purchase' ? money(r.max_purchase_price) : rent(r.max_rent, r.rent_basis) || '—'}</div></div>
        <div className="stat"><div className="k">Where</div><div className="v sm">{r.requirement_locations.map((l: any) => l.submarkets?.name ?? l.markets?.name).join(', ') || 'Anywhere'}</div></div>
        <div className="stat"><div className="k">Target opening</div><div className="v sm">{date(r.target_open_on) || '—'}</div></div>
      </div>
      <div className="cols">
        <section className="panel">
          <h3>Needs</h3>
          <dl>
            {r.business_concept && <><dt>Concept</dt><dd>{r.business_concept}</dd></>}
            {r.retail_category_code && <><dt>Category</dt><dd>{label(r.retail_category_code)}</dd></>}
            {r.min_frontage_ft && <><dt>Frontage</dt><dd>{r.min_frontage_ft} ft min</dd></>}
            <dt>Build-out</dt><dd>{[r.needs_restaurant_ready && 'Restaurant ready', r.needs_venting && 'Venting', r.needs_drive_thru && 'Drive-thru'].filter(Boolean).join(', ') || 'No special needs'}</dd>
            {r.co_tenancy_preferences && <><dt>Co-tenancy</dt><dd>{r.co_tenancy_preferences}</dd></>}
            {r.deal_breakers && <><dt>Deal breakers</dt><dd>{r.deal_breakers}</dd></>}
            <dt>Financials</dt><dd>{label(r.financial_qualification)}</dd>
          </dl>
          <h3>Deals</h3>
          <ul className="list">
            {r.deals.map((d: any) => <li key={d.id}><Link to={`/deals/${d.id}`}>{d.name}</Link><span className="muted">{money(d.estimated_commission)} <Pill value={d.stage} /></span></li>)}
            {r.deals.length === 0 && <li className="muted">No deals yet.</li>}
          </ul>
        </section>
        <section className="panel">
          <h3>Spaces that fit the size{r.needs_restaurant_ready ? ' and restaurant needs' : ''}</h3>
          <ul className="list">
            {r.matches.map((s: any) => (
              <li key={s.space_id}><Link to={`/properties/${s.property_id}`}>{s.property_name || s.address}, suite {s.suite}</Link>
                <span className="muted">{sf(s.available_sf)}{s.asking_rent ? ` · ${rent(s.asking_rent, s.rent_basis)}` : ''} · {label(s.availability_status)}</span></li>
            ))}
            {r.matches.length === 0 && <li className="muted">No available spaces in that size range right now.</li>}
          </ul>
        </section>
      </div>
      <Timeline target="requirement_id" id={r.id} />
    </>
  )
}
