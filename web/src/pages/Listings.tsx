import { useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { supabase } from '../lib/supabase'
import { useData } from '../lib/useData'
import { useOrg } from '../lib/session'
import { date, ENUMS, label, money, rent, sf } from '../lib/format'
import { Empty, FormModal, Loading, PageHead, Pill } from '../components/ui'
import { StatusControl } from '../components/StatusControl'
import { Timeline } from '../components/Timeline'

const LIVE = ['active', 'marketing', 'under_negotiation', 'under_loi', 'under_contract']

export function Listings() {
  const { orgId } = useOrg()
  const nav = useNavigate()
  const [show, setShow] = useState<'live' | 'all'>('live')
  const [adding, setAdding] = useState(false)
  const { data, error, loading, reload } = useData(() => supabase.from('listings')
    .select('id, title, status, transaction_type, asking_rent, rent_basis, asking_price, lease_structure, expires_on, properties(id, name, addresses(line1)), listing_spaces(property_spaces(available_sf))')
    .eq('org_id', orgId).is('deleted_at', null).order('updated_at', { ascending: false }), [orgId])
  const { data: props } = useData(() => supabase.from('properties').select('id, name, addresses(line1)').eq('org_id', orgId).is('deleted_at', null).order('name'), [orgId])

  const rows = ((data as any[]) ?? []).filter((l) => show === 'all' || LIVE.includes(l.status) || ['draft', 'pending_agreement'].includes(l.status))
  return (
    <>
      <PageHead title="Listings" sub="Spaces you are marketing for landlords and owners" actions={<button onClick={() => setAdding(true)}>Add listing</button>} />
      <div className="tabs">
        <button className={show === 'live' ? 'on' : ''} onClick={() => setShow('live')}>Current</button>
        <button className={show === 'all' ? 'on' : ''} onClick={() => setShow('all')}>All, including leased and expired</button>
      </div>
      <Loading error={error} loading={loading && !data} />
      <div className="scroll">
        <table className="stack">
          <thead><tr><th>Listing</th><th>Type</th><th>Asking</th><th>Size</th><th>Expires</th><th>Status</th></tr></thead>
          <tbody>
            {rows.map((l) => (
              <tr key={l.id} className="click" onClick={() => nav(`/listings/${l.id}`)}>
                <td><Link to={`/listings/${l.id}`}>{l.title || l.properties?.name}</Link><div className="muted small">{l.properties?.addresses?.line1}</div></td>
                <td>{label(l.transaction_type)}</td>
                <td>{l.transaction_type === 'sale' ? money(l.asking_price) : rent(l.asking_rent, l.rent_basis)}<div className="muted small">{label(l.lease_structure)}</div></td>
                <td>{sf(l.listing_spaces?.reduce((s: number, x: any) => s + Number(x.property_spaces?.available_sf ?? 0), 0) || null)}</td>
                <td>{date(l.expires_on)}</td>
                <td><Pill value={l.status} /></td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {data && rows.length === 0 && <Empty>No listings.</Empty>}
      {adding && (
        <FormModal title="Add listing" onClose={() => setAdding(false)}
          fields={[
            { name: 'property_id', label: 'Property', type: 'select', required: true, options: ((props as any[]) ?? []).map((p) => ({ value: p.id, label: p.name ? `${p.name} (${p.addresses?.line1})` : p.addresses?.line1 })) },
            { name: 'title', label: 'Listing title', placeholder: 'Corner retail on Bedford Ave' },
            { name: 'transaction_type', label: 'For', type: 'select', required: true, half: true, options: ENUMS.listing_transaction_type, initial: 'lease' },
            { name: 'lease_structure', label: 'Lease structure', type: 'select', half: true, options: ['nnn', 'modified_gross', 'full_service_gross', 'gross', 'absolute_net', 'percentage', 'other'] },
            { name: 'asking_rent', label: 'Asking rent', type: 'number', half: true },
            { name: 'rent_basis', label: 'Rent basis', type: 'select', half: true, options: ENUMS.rent_basis, initial: 'per_sf_year' },
            { name: 'asking_price', label: 'Asking price (sales)', type: 'number', half: true },
            { name: 'expires_on', label: 'Listing expires', type: 'date', half: true },
            { name: 'description', label: 'Description', type: 'textarea' },
          ]}
          onSubmit={async (v) => {
            const { data: l, error } = await supabase.from('listings').insert({
              org_id: orgId, property_id: v.property_id, title: v.title || null, transaction_type: v.transaction_type, status: 'draft',
              lease_structure: v.lease_structure || null, asking_rent: v.asking_rent ? Number(v.asking_rent) : null,
              rent_basis: v.asking_rent ? v.rent_basis || null : null, asking_price: v.asking_price ? Number(v.asking_price) : null,
              expires_on: v.expires_on || null, description: v.description || null,
            }).select('id').single()
            if (error) return error.message
            reload()
            nav(`/listings/${l.id}`)
            return null
          }} />
      )}
    </>
  )
}

export function ListingDetail() {
  const { id } = useParams()
  const { orgId } = useOrg()
  const [linking, setLinking] = useState(false)
  const { data, error, loading, reload } = useData(async () => {
    const [l, agreements, inquiries] = await Promise.all([
      supabase.from('listings').select(`*, properties(id, name, addresses(line1, city, postal_code), property_spaces(id, suite, available_sf, deleted_at)),
        landlord:companies!listings_org_id_landlord_company_id_fkey(id, legal_name), landlord_contact:contacts!listings_org_id_landlord_contact_id_fkey(id, full_name),
        listing_spaces(space_id, property_spaces(id, suite, available_sf, frontage_ft, availability_status))`).eq('id', id!).single(),
      supabase.from('listing_agreements').select('*').eq('listing_id', id!),
      supabase.from('listing_inquiries').select('id, channel, received_at, message, contacts!listing_inquiries_org_id_contact_id_fkey(id, full_name), companies!listing_inquiries_org_id_company_id_fkey(id, legal_name)').eq('listing_id', id!).order('received_at', { ascending: false }),
    ])
    return { data: { l: l.data, agreements: agreements.data ?? [], inquiries: inquiries.data ?? [] }, error: l.error ?? agreements.error ?? inquiries.error }
  }, [id])

  if (!data?.l) return <Loading error={error} loading={loading} />
  const l: any = data.l
  const loadErr = error
  const linked = new Set(l.listing_spaces.map((s: any) => s.space_id))
  const unlinked = (l.properties?.property_spaces ?? []).filter((s: any) => !s.deleted_at && !linked.has(s.id))
  return (
    <>
      <PageHead title={l.title || l.properties?.name}
        sub={<><Link to={`/properties/${l.properties?.id}`}>{l.properties?.addresses?.line1}</Link> · {label(l.transaction_type)} · {label(l.exclusivity)}</>}
        actions={<StatusControl entity="listing" id={l.id} value={l.status} options={ENUMS.listing_status} onChanged={reload} />} />
      {loadErr && <p className="error">Some details could not load: {loadErr}</p>}
      <div className="stats">
        <div className="stat"><div className="k">Asking</div><div className="v sm">{l.transaction_type === 'sale' ? money(l.asking_price) : rent(l.asking_rent, l.rent_basis) || '—'}</div><div className="note">{label(l.lease_structure)}</div></div>
        <div className="stat"><div className="k">Landlord</div><div className="v sm">{l.landlord ? <Link to={`/companies/${l.landlord.id}`}>{l.landlord.legal_name}</Link> : '—'}</div>{l.landlord_contact && <div className="note"><Link to={`/contacts/${l.landlord_contact.id}`}>{l.landlord_contact.full_name}</Link></div>}</div>
        <div className="stat"><div className="k">Term</div><div className="v sm">{date(l.starts_on) || '—'}</div><div className="note">to {date(l.expires_on) || '—'}</div></div>
        <div className="stat"><div className="k">Inquiries</div><div className="v sm">{data.inquiries.length}</div></div>
      </div>
      {l.description && <section className="panel"><p>{l.description}</p></section>}
      <div className="cols">
        <section className="panel">
          <div className="panelhead"><h3>Spaces in this listing</h3>{unlinked.length > 0 && <button className="small" onClick={() => setLinking(true)}>Add space</button>}</div>
          <ul className="list">
            {l.listing_spaces.map((s: any) => s.property_spaces && (
              <li key={s.space_id}>Suite {s.property_spaces.suite}<span className="muted">{sf(s.property_spaces.available_sf)}{s.property_spaces.frontage_ft ? ` · ${s.property_spaces.frontage_ft} ft frontage` : ''} <Pill value={s.property_spaces.availability_status} /></span></li>
            ))}
            {l.listing_spaces.length === 0 && <li className="muted">No spaces yet. A lease listing needs one before it can go active.</li>}
          </ul>
          <h3>Listing agreement</h3>
          <ul className="list">
            {data.agreements.map((a: any) => (
              <li key={a.id}>{label(a.status)}{a.signed_on && ` ${date(a.signed_on)}`}<span className="muted">{a.commission_pct ? `${a.commission_pct}% ` : ''}{label(a.commission_basis)}{a.expires_on && ` · expires ${date(a.expires_on)}`}</span></li>
            ))}
            {data.agreements.length === 0 && <li className="muted">No agreement on file. A listing goes active only with a signed agreement.</li>}
          </ul>
        </section>
        <section className="panel">
          <h3>Inquiries</h3>
          <ul className="list">
            {data.inquiries.map((i: any) => (
              <li key={i.id}>{i.contacts ? <Link to={`/contacts/${i.contacts.id}`}>{i.contacts.full_name}</Link> : i.companies?.legal_name ?? 'Unknown'}
                <span className="muted">{date(i.received_at)} · {label(i.channel)}{i.message && ` · ${i.message}`}</span></li>
            ))}
            {data.inquiries.length === 0 && <li className="muted">No inquiries yet.</li>}
          </ul>
        </section>
      </div>
      <Timeline target="listing_id" id={l.id} />
      {linking && (
        <FormModal title="Add space to listing" onClose={() => setLinking(false)}
          fields={[{ name: 'space_id', label: 'Space', type: 'select', required: true, options: unlinked.map((s: any) => ({ value: s.id, label: `Suite ${s.suite} (${sf(s.available_sf)})` })) }]}
          onSubmit={async (v) => {
            const { error } = await supabase.from('listing_spaces').insert({ org_id: orgId, listing_id: l.id, space_id: v.space_id })
            if (error) return error.message
            reload()
            return null
          }} />
      )}
    </>
  )
}
