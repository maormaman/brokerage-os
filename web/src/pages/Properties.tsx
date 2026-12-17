import { useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { supabase } from '../lib/supabase'
import { useData } from '../lib/useData'
import { useOrg } from '../lib/session'
import { date, ENUMS, label, money, num, rent, sf } from '../lib/format'
import { clean, Empty, FormModal, Loading, PageHead, Pill } from '../components/ui'
import { StatusControl } from '../components/StatusControl'
import { Timeline } from '../components/Timeline'

const PROP_COLS = `id, name, status, building_sf, property_type_code, occupancy_pct,
  addresses(line1, city, state, postal_code), markets(name), submarkets(name),
  property_spaces(id, available_sf, availability_status, deleted_at)`

export function Properties() {
  const { orgId } = useOrg()
  const nav = useNavigate()
  const [q, setQ] = useState('')
  const [market, setMarket] = useState('')
  const [adding, setAdding] = useState(false)
  const { data, error, loading, reload } = useData(() => {
    let query = supabase.from('properties').select(PROP_COLS).eq('org_id', orgId).is('deleted_at', null).order('name')
    if (market) query = query.eq('market_id', market)
    return query
  }, [orgId, market])
  const { data: lookups } = useData(async () => {
    const [m, s, t] = await Promise.all([
      supabase.from('markets').select('id, name').eq('org_id', orgId).order('name'),
      supabase.from('submarkets').select('id, name, market_id').eq('org_id', orgId).order('name'),
      supabase.from('property_types').select('code, label, parent_code').order('sort'),
    ])
    return { data: { markets: m.data ?? [], submarkets: s.data ?? [], types: t.data ?? [] }, error: m.error }
  }, [orgId])

  const needle = q.trim().toLowerCase()
  const rows = ((data as any[]) ?? []).filter((p) => !needle ||
    [p.name, p.addresses?.line1, p.submarkets?.name, p.addresses?.postal_code].some((x) => x?.toLowerCase().includes(needle)))

  return (
    <>
      <PageHead title="Properties" sub="Buildings and retail spaces you track across the five boroughs" actions={<button onClick={() => setAdding(true)}>Add property</button>} />
      <div className="filters">
        <input className="search" type="search" placeholder="Search name, address, neighborhood or ZIP" value={q} onChange={(e) => setQ(e.target.value)} />
        <select value={market} onChange={(e) => setMarket(e.target.value)} aria-label="Borough">
          <option value="">All boroughs</option>
          {lookups?.markets.map((m: any) => <option key={m.id} value={m.id}>{m.name}</option>)}
        </select>
      </div>
      <Loading error={error} loading={loading && !data} />
      <div className="scroll">
        <table className="stack">
          <thead><tr><th>Property</th><th>Neighborhood</th><th>Type</th><th>Building</th><th>Available</th><th>Status</th></tr></thead>
          <tbody>
            {rows.map((p) => {
              const spaces = (p.property_spaces ?? []).filter((s: any) => !s.deleted_at)
              const avail = spaces.filter((s: any) => ['available', 'coming_available'].includes(s.availability_status))
              return (
                <tr key={p.id} className="click" onClick={() => nav(`/properties/${p.id}`)}>
                  <td><Link to={`/properties/${p.id}`}>{p.name || p.addresses?.line1}</Link><div className="muted small">{p.addresses?.line1}, {p.addresses?.city} {p.addresses?.postal_code}</div></td>
                  <td>{[p.submarkets?.name, p.markets?.name].filter(Boolean).join(', ')}</td>
                  <td>{label(p.property_type_code)}</td>
                  <td>{sf(p.building_sf)}</td>
                  <td>{avail.length} of {spaces.length} spaces{avail.length > 0 && <div className="muted small">{sf(avail.reduce((s: number, x: any) => s + Number(x.available_sf ?? 0), 0))}</div>}</td>
                  <td><Pill value={p.status} /></td>
                </tr>
              )
            })}
          </tbody>
        </table>
      </div>
      {data && rows.length === 0 && <Empty>No properties match.</Empty>}
      {adding && lookups && (
        <FormModal title="Add property" onClose={() => setAdding(false)}
          fields={[
            { name: 'name', label: 'Property name', placeholder: 'Optional, e.g. The Corner Building' },
            { name: 'line1', label: 'Street address', required: true, placeholder: '123 Main St' },
            { name: 'city', label: 'City', half: true, initial: 'New York' },
            { name: 'postal_code', label: 'ZIP', half: true },
            { name: 'market_id', label: 'Borough', type: 'select', half: true, required: true, options: lookups.markets.map((m: any) => ({ value: m.id, label: m.name })) },
            { name: 'submarket_id', label: 'Neighborhood', type: 'select', half: true, options: lookups.submarkets.map((s: any) => ({ value: s.id, label: `${s.name} (${lookups.markets.find((m: any) => m.id === s.market_id)?.name ?? ''})` })) },
            { name: 'property_type_code', label: 'Type', type: 'select', half: true, options: lookups.types.map((t: any) => ({ value: t.code, label: t.label })) },
            { name: 'building_sf', label: 'Building SF', type: 'number', half: true },
          ]}
          onSubmit={async (v) => {
            const { data: a, error } = await supabase.from('addresses').insert({
              org_id: orgId, line1: v.line1, city: v.city || null, state: 'NY', postal_code: v.postal_code || null, country: 'US',
            }).select('id').single()
            if (error) return error.message
            const { data: p, error: e2 } = await supabase.from('properties').insert({
              org_id: orgId, address_id: a.id, name: v.name || null, market_id: v.market_id, submarket_id: v.submarket_id || null,
              property_type_code: v.property_type_code || null, building_sf: v.building_sf ? Number(v.building_sf) : null,
            }).select('id').single()
            if (e2) return e2.message
            reload()
            nav(`/properties/${p.id}`)
            return null
          }} />
      )}
    </>
  )
}

export function PropertyDetail() {
  const { id } = useParams()
  const { orgId } = useOrg()
  const [addingSpace, setAddingSpace] = useState(false)
  const { data, error, loading, reload } = useData(async () => {
    const [p, spaces, listings, tenants] = await Promise.all([
      supabase.from('properties').select('*, addresses(line1, city, state, postal_code), markets(name), submarkets(name)').eq('id', id!).single(),
      supabase.from('property_spaces').select('*').eq('property_id', id!).is('deleted_at', null).order('suite'),
      supabase.from('listings').select('id, title, status, transaction_type, asking_rent, rent_basis, asking_price, expires_on').eq('property_id', id!).is('deleted_at', null),
      supabase.from('property_tenants').select('id, lease_start, lease_end, sf, rent_amount, rent_basis, space_id, companies!property_tenants_org_id_tenant_company_id_fkey(id, legal_name)').eq('property_id', id!),
    ])
    return { data: { p: p.data, spaces: spaces.data ?? [], listings: listings.data ?? [], tenants: tenants.data ?? [] }, error: p.error ?? spaces.error ?? tenants.error }
  }, [id])

  if (!data?.p) return <Loading error={error} loading={loading} />
  const p: any = data.p
  return (
    <>
      {error && <p className="error">Some details could not load: {error}</p>}
      <PageHead title={p.name || p.addresses?.line1}
        sub={[p.addresses && `${p.addresses.line1}, ${p.addresses.city ?? ''} ${p.addresses.postal_code ?? ''}`, p.submarkets?.name, p.markets?.name].filter(Boolean).join(' · ')}
        actions={<StatusControl entity="property" id={p.id} value={p.status} options={ENUMS.property_status} onChanged={reload} />} />
      <div className="stats">
        <div className="stat"><div className="k">Type</div><div className="v sm">{label(p.property_type_code) || '—'}</div></div>
        <div className="stat"><div className="k">Building</div><div className="v sm">{sf(p.building_sf) || '—'}</div></div>
        <div className="stat"><div className="k">Year built</div><div className="v sm">{p.year_built ?? '—'}</div></div>
        <div className="stat"><div className="k">Zoning</div><div className="v sm">{p.zoning_code ?? '—'}</div></div>
      </div>
      <section className="panel">
        <div className="panelhead"><h3>Spaces</h3><button className="small" onClick={() => setAddingSpace(true)}>Add space</button></div>
        <div className="scroll">
          <table className="stack">
            <thead><tr><th>Suite</th><th>Size</th><th>Frontage</th><th>Features</th><th>Available</th><th>Status</th></tr></thead>
            <tbody>
              {data.spaces.map((s: any) => (
                <tr key={s.id}>
                  <td>{s.suite}{s.floor && <div className="muted small">Floor {s.floor}</div>}</td>
                  <td>{sf(s.available_sf ?? s.total_sf)}{s.min_divisible_sf && <div className="muted small">divisible to {num(s.min_divisible_sf)}</div>}</td>
                  <td>{s.frontage_ft ? `${s.frontage_ft} ft` : ''}</td>
                  <td className="small">{[s.restaurant_ready && 'Restaurant ready', s.venting && 'Venting', s.grease_trap && 'Grease trap', s.outdoor_seating && 'Outdoor seating', s.end_cap && 'Corner / end cap', s.drive_thru && 'Drive-thru'].filter(Boolean).join(', ')}</td>
                  <td>{date(s.available_on)}</td>
                  <td><StatusControl entity="space" id={s.id} value={s.availability_status} options={ENUMS.space_status} onChanged={reload} /></td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        {data.spaces.length === 0 && <Empty>No spaces yet.</Empty>}
      </section>
      <div className="cols">
        <section className="panel">
          <h3>Listings</h3>
          <ul className="list">
            {data.listings.map((l: any) => (
              <li key={l.id}><Link to={`/listings/${l.id}`}>{l.title || label(l.transaction_type)}</Link><span className="muted">{l.transaction_type === 'sale' ? money(l.asking_price) : rent(l.asking_rent, l.rent_basis)} <Pill value={l.status} /></span></li>
            ))}
            {data.listings.length === 0 && <li className="muted">No listings.</li>}
          </ul>
        </section>
        <section className="panel">
          <h3>Tenants</h3>
          <ul className="list">
            {data.tenants.map((t: any) => (
              <li key={t.id}>{t.companies ? <Link to={`/companies/${t.companies.id}`}>{t.companies.legal_name}</Link> : 'Unknown tenant'}
                <span className="muted">{sf(t.sf)}{t.lease_end && ` · lease ends ${date(t.lease_end)}`}</span></li>
            ))}
            {data.tenants.length === 0 && <li className="muted">No tenants recorded.</li>}
          </ul>
        </section>
      </div>
      <Timeline target="property_id" id={p.id} />
      {addingSpace && (
        <FormModal title="Add space" onClose={() => setAddingSpace(false)}
          fields={[
            { name: 'suite', label: 'Suite / unit', required: true, half: true },
            { name: 'floor', label: 'Floor', half: true, placeholder: 'Ground' },
            { name: 'total_sf', label: 'Total SF', type: 'number', half: true },
            { name: 'available_sf', label: 'Available SF', type: 'number', half: true },
            { name: 'frontage_ft', label: 'Frontage (ft)', type: 'number', half: true },
            { name: 'ceiling_height_ft', label: 'Ceiling height (ft)', type: 'number', half: true },
            { name: 'available_on', label: 'Available on', type: 'date', half: true },
            { name: 'existing_use', label: 'Existing / last use', half: true },
            { name: 'restaurant_ready', label: 'Restaurant ready', type: 'checkbox' },
            { name: 'venting', label: 'Venting', type: 'checkbox' },
            { name: 'end_cap', label: 'Corner / end cap', type: 'checkbox' },
          ]}
          onSubmit={async (v) => {
            const { error } = await supabase.from('property_spaces').insert({
              org_id: orgId, property_id: p.id, availability_status: 'available',
              ...clean(v, ['total_sf', 'available_sf', 'frontage_ft', 'ceiling_height_ft']),
            })
            if (error) return error.message
            reload()
            return null
          }} />
      )}
    </>
  )
}
