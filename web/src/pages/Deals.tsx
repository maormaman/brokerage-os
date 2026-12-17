import { useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { supabase } from '../lib/supabase'
import { useData } from '../lib/useData'
import { useOrg } from '../lib/session'
import { date, ENUMS, label, money, rent } from '../lib/format'
import { FormModal, Loading, PageHead, Pill } from '../components/ui'
import { StatusControl } from '../components/StatusControl'
import { Timeline } from '../components/Timeline'

const BOARD = ['opportunity_identified', 'qualified', 'requirements_confirmed', 'properties_presented', 'showing_scheduled', 'negotiation',
  'loi_submitted', 'loi_accepted', 'due_diligence', 'contract_negotiation', 'executed', 'commission_pending', 'on_hold']

export function Deals() {
  const { orgId } = useOrg()
  const nav = useNavigate()
  const [adding, setAdding] = useState(false)
  const [dragErr, setDragErr] = useState<string | null>(null)
  const [over, setOver] = useState<string | null>(null)
  const { data, error, loading, reload } = useData(async () => {
    const [open, done] = await Promise.all([
      supabase.from('v_open_deals').select('*').eq('org_id', orgId),
      supabase.from('deals').select('id, name, stage, representation, currency, estimated_commission, executed_on, expected_close_on, updated_at').eq('org_id', orgId).in('stage', ['executed', 'commission_pending', 'closed', 'lost']).is('deleted_at', null).order('updated_at', { ascending: false }).limit(40),
    ])
    const late = ((done.data ?? []) as any[]).filter((d) => ['executed', 'commission_pending'].includes(d.stage))
    return {
      data: { open: [...((open.data ?? []) as any[]), ...late], done: ((done.data ?? []) as any[]).filter((d) => ['closed', 'lost'].includes(d.stage)).slice(0, 20) },
      error: open.error ?? done.error,
    }
  }, [orgId])
  const { data: lookups } = useData(async () => {
    const [r, l] = await Promise.all([
      supabase.from('client_requirements').select('id, title').eq('org_id', orgId).is('deleted_at', null).not('status', 'in', '(fulfilled,closed)'),
      supabase.from('listings').select('id, title, property_id').eq('org_id', orgId).is('deleted_at', null),
    ])
    return { data: { reqs: r.data ?? [], listings: l.data ?? [] }, error: r.error }
  }, [orgId])

  async function move(id: string, stage: string) {
    setDragErr(null)
    let reason: string | null = null
    if (stage === 'lost') reason = window.prompt('Why was it lost?') || null
    const { error } = await supabase.rpc('change_status', { p_entity: 'deal', p_id: id, p_status: stage, p_reason: reason })
    if (error) setDragErr(error.message)
    reload()
  }

  const deals = data?.open ?? []
  const active = deals.filter((d) => !['executed', 'commission_pending'].includes(d.stage))
  const weighted = active.reduce((s, d) => s + Number(d.weighted_commission ?? 0), 0)
  return (
    <>
      <PageHead title="Deal pipeline" sub={data ? `${active.length} open deals · ${money(active.reduce((s, d) => s + Number(d.estimated_commission ?? 0), 0))} estimated · ${money(weighted)} weighted by probability` : ''}
        actions={<button onClick={() => setAdding(true)}>New deal</button>} />
      <p className="muted small">Drag a card to another stage, or open it to change details.</p>
      {dragErr && <p className="error">{dragErr}</p>}
      <Loading error={error} loading={loading && !data} />
      <div className="board">
        {BOARD.map((stage) => {
          const col = deals.filter((d) => d.stage === stage)
          return (
            <div key={stage} className={`col ${over === stage ? 'over' : ''} ${col.length === 0 ? 'empty' : ''}`}
              onDragOver={(e) => { e.preventDefault(); setOver(stage) }}
              onDragLeave={() => setOver(null)}
              onDrop={(e) => { e.preventDefault(); setOver(null); const id = e.dataTransfer.getData('text/plain'); const d = deals.find((x) => x.id === id); if (d && d.stage !== stage) move(id, stage) }}>
              <div className="colhead"><span>{label(stage)}</span><em>{col.length}</em></div>
              <div className="colsum">{col.length > 0 && money(col.reduce((s, d) => s + Number(d.estimated_commission ?? 0), 0))}</div>
              {col.map((d) => (
                <div key={d.id} className="card" draggable onDragStart={(e) => e.dataTransfer.setData('text/plain', d.id)} onClick={() => nav(`/deals/${d.id}`)}>
                  <div className="title">{d.name}</div>
                  <div className="small muted">{[d.client_name, d.property_name].filter(Boolean).join(' · ')}</div>
                  <div className="meta">
                    <span>{money(d.estimated_commission, d.currency)}</span>
                    <span className="muted">{d.probability_pct != null ? `${Math.round(d.probability_pct)}%` : ''}</span>
                  </div>
                  <div className="small muted">{d.representation ? `${label(d.representation)} rep · ` : ''}{d.days_in_stage != null ? `${d.days_in_stage}d in stage` : d.executed_on ? `executed ${date(d.executed_on)}` : ''}{d.expected_close_on && !d.executed_on ? ` · close ${date(d.expected_close_on)}` : ''}</div>
                </div>
              ))}
            </div>
          )
        })}
      </div>
      {data && data.done.length > 0 && (
        <section className="panel">
          <h3>Recently closed or lost</h3>
          <ul className="list">
            {data.done.map((d) => <li key={d.id}><Link to={`/deals/${d.id}`}>{d.name}</Link><span className="muted">{money(d.estimated_commission)} <Pill value={d.stage} /></span></li>)}
          </ul>
        </section>
      )}
      {adding && lookups && (
        <FormModal title="New deal" onClose={() => setAdding(false)}
          fields={[
            { name: 'name', label: 'Deal name', required: true, placeholder: 'Joe’s Pizza at 214 Bedford Ave' },
            { name: 'deal_type', label: 'Type', type: 'select', required: true, half: true, options: ENUMS.deal_type, initial: 'lease' },
            { name: 'representation', label: 'You represent', type: 'select', required: true, half: true, options: ENUMS.deal_representation, initial: 'landlord' },
            { name: 'stage', label: 'Stage', type: 'select', half: true, options: BOARD.slice(0, 10), initial: 'opportunity_identified' },
            { name: 'expected_close_on', label: 'Expected close', type: 'date', half: true },
            { name: 'estimated_commission', label: 'Estimated commission ($)', type: 'number', half: true },
            { name: 'expected_value', label: 'Deal value ($)', type: 'number', half: true },
            { name: 'listing_id', label: 'Listing', type: 'select', half: true, options: lookups.listings.map((l: any) => ({ value: l.id, label: l.title ?? 'Untitled listing' })) },
            { name: 'requirement_id', label: 'Tenant requirement', type: 'select', half: true, options: lookups.reqs.map((r: any) => ({ value: r.id, label: r.title })) },
          ]}
          onSubmit={async (v) => {
            const { data: d, error } = await supabase.from('deals').insert({
              org_id: orgId, name: v.name, deal_type: v.deal_type, representation: v.representation, stage: v.stage || 'opportunity_identified',
              expected_close_on: v.expected_close_on || null, estimated_commission: v.estimated_commission ? Number(v.estimated_commission) : null,
              expected_value: v.expected_value ? Number(v.expected_value) : null, listing_id: v.listing_id || null, requirement_id: v.requirement_id || null,
            }).select('id').single()
            if (error) return error.message
            const listing = lookups.listings.find((l: any) => l.id === v.listing_id)
            if (listing) await supabase.from('deal_properties').insert({ org_id: orgId, deal_id: d.id, property_id: listing.property_id, listing_id: listing.id, is_primary: true })
            reload()
            nav(`/deals/${d.id}`)
            return null
          }} />
      )}
    </>
  )
}

export function DealDetail() {
  const { id } = useParams()
  const { orgId, members } = useOrg()
  const [editing, setEditing] = useState(false)
  const { data, error, loading, reload } = useData(async () => {
    const r = await supabase.from('deals').select(`*,
      deal_participants(id, role, side, contacts(id, full_name), companies(id, legal_name)),
      deal_properties(id, is_primary, properties(id, name, addresses(line1)), property_spaces(suite)),
      deal_terms(id, version, term_type, offered_by, base_rent, rent_basis, term_months, free_rent_months, ti_allowance, purchase_price, effective_on),
      letters_of_intent(id, from_party, status, sent_on, expires_on, responded_on),
      deal_milestones(id, title, milestone_type, due_on, completed_on, status),
      commissions(id, status, basis, rate_pct, gross_amount, currency, due_on, commission_splits(id, recipient_role, recipient_user_id, split_pct, amount, companies!commission_splits_org_id_recipient_company_id_fkey(legal_name), contacts!commission_splits_org_id_recipient_contact_id_fkey(full_name)), commission_payments(amount))`).eq('id', id!).single()
    return r
  }, [id])

  if (!data) return <Loading error={error} loading={loading} />
  const d: any = data
  const terms = [...d.deal_terms].sort((a: any, b: any) => b.version - a.version)
  const milestones = [...d.deal_milestones].sort((a: any, b: any) => (a.due_on ?? '').localeCompare(b.due_on ?? ''))
  return (
    <>
      <PageHead title={d.name} sub={`${label(d.deal_type)} · ${label(d.representation)} representation`}
        actions={<><StatusControl entity="deal" id={d.id} value={d.stage} options={ENUMS.deal_stage} onChanged={reload} /><button className="ghost" onClick={() => setEditing(true)}>Edit</button></>} />
      <div className="stats">
        <div className="stat"><div className="k">Estimated commission</div><div className="v sm">{money(d.estimated_commission, d.currency) || '—'}</div></div>
        <div className="stat"><div className="k">Probability</div><div className="v sm">{d.probability_pct != null ? `${Math.round(d.probability_pct)}%` : '—'}</div><div className="note">{label(d.probability_source)}</div></div>
        <div className="stat"><div className="k">Deal value</div><div className="v sm">{money(d.expected_value, d.currency) || '—'}</div></div>
        <div className="stat"><div className="k">{d.executed_on ? 'Executed' : 'Expected close'}</div><div className="v sm">{date(d.executed_on ?? d.expected_close_on) || '—'}</div></div>
      </div>
      {d.lost_reason && <p className="error">Lost: {d.lost_reason}</p>}
      <div className="cols">
        <section className="panel">
          <h3>Parties</h3>
          <ul className="list">
            {d.deal_participants.map((p: any) => (
              <li key={p.id}>{p.contacts ? <Link to={`/contacts/${p.contacts.id}`}>{p.contacts.full_name}</Link> : p.companies ? <Link to={`/companies/${p.companies.id}`}>{p.companies.legal_name}</Link> : '—'}
                <span className="muted">{label(p.role)}{p.side ? ` · ${label(p.side)} side` : ''}</span></li>
            ))}
            {d.deal_participants.length === 0 && <li className="muted">No parties added.</li>}
          </ul>
          <h3>Property</h3>
          <ul className="list">
            {d.deal_properties.map((p: any) => (
              <li key={p.id}><Link to={`/properties/${p.properties?.id}`}>{p.properties?.name || p.properties?.addresses?.line1}</Link><span className="muted">{p.property_spaces?.suite ? `Suite ${p.property_spaces.suite}` : ''}</span></li>
            ))}
            {d.deal_properties.length === 0 && <li className="muted">No property linked.</li>}
          </ul>
          {d.listing_id && <p><Link to={`/listings/${d.listing_id}`}>Open the listing</Link></p>}
          {d.requirement_id && <p><Link to={`/requirements/${d.requirement_id}`}>Open the tenant requirement</Link></p>}
        </section>
        <section className="panel">
          <h3>Milestones</h3>
          <ul className="list">
            {milestones.map((m: any) => (
              <li key={m.id}>{m.title}<span className="muted">{m.completed_on ? `Done ${date(m.completed_on)}` : `Due ${date(m.due_on)}`} · {label(m.status)}</span></li>
            ))}
            {milestones.length === 0 && <li className="muted">None.</li>}
          </ul>
          <h3>Terms</h3>
          <ul className="list">
            {terms.map((t: any) => (
              <li key={t.id}>v{t.version} {label(t.term_type)}{t.offered_by ? ` from ${t.offered_by}` : ''}
                <span className="muted">{t.purchase_price ? money(t.purchase_price) : rent(t.base_rent, t.rent_basis)}{t.term_months ? ` · ${t.term_months} months` : ''}{t.free_rent_months ? ` · ${t.free_rent_months} free` : ''}{t.ti_allowance ? ` · TI ${money(t.ti_allowance)}` : ''}</span></li>
            ))}
            {terms.length === 0 && <li className="muted">No terms yet.</li>}
          </ul>
          {d.letters_of_intent.length > 0 && <><h3>LOIs</h3>
            <ul className="list">{d.letters_of_intent.map((l: any) => (
              <li key={l.id}>From {l.from_party}<span className="muted">{label(l.status)} · sent {date(l.sent_on)}{l.expires_on ? ` · expires ${date(l.expires_on)}` : ''}</span></li>
            ))}</ul></>}
        </section>
      </div>
      <section className="panel">
        <h3>Commission</h3>
        {d.commissions.map((c: any) => {
          const paid = c.commission_payments.reduce((s: number, p: any) => s + Number(p.amount), 0)
          return (
            <div key={c.id} className="commission">
              <div><strong>{money(c.gross_amount, c.currency)}</strong> <Pill value={c.status} /> <span className="muted">{c.rate_pct ? `${c.rate_pct}% of ` : ''}{label(c.basis)}{c.due_on ? ` · due ${date(c.due_on)}` : ''} · {money(paid)} paid</span></div>
              {c.commission_splits.length > 0 && <ul className="list">{c.commission_splits.map((s: any) => (
                <li key={s.id}>{members.find((m) => m.user_id === s.recipient_user_id)?.name ?? s.companies?.legal_name ?? s.contacts?.full_name ?? 'Unassigned'}<span className="muted">{label(s.recipient_role)} · {s.split_pct}% · {money(s.amount ?? (c.gross_amount != null && s.split_pct != null ? (c.gross_amount * s.split_pct) / 100 : null))}</span></li>))}</ul>}
            </div>
          )
        })}
        {d.commissions.length === 0 && <p className="muted">No commission recorded yet. One is created from the estimate when the deal is executed.</p>}
      </section>
      <Timeline target="deal_id" id={d.id} />
      {editing && (
        <FormModal title="Edit deal" onClose={() => setEditing(false)}
          fields={[
            { name: 'name', label: 'Deal name', required: true, initial: d.name },
            { name: 'estimated_commission', label: 'Estimated commission ($)', type: 'number', half: true, initial: d.estimated_commission?.toString() ?? '' },
            { name: 'expected_value', label: 'Deal value ($)', type: 'number', half: true, initial: d.expected_value?.toString() ?? '' },
            { name: 'expected_close_on', label: 'Expected close', type: 'date', half: true, initial: d.expected_close_on ?? '' },
            { name: 'probability_pct', label: 'Probability % (blank = stage default)', type: 'number', half: true, initial: d.probability_source === 'manual' ? d.probability_pct?.toString() ?? '' : '' },
          ]}
          onSubmit={async (v) => {
            const manual = v.probability_pct !== ''
            const { error } = await supabase.from('deals').update({
              name: v.name, estimated_commission: v.estimated_commission ? Number(v.estimated_commission) : null,
              expected_value: v.expected_value ? Number(v.expected_value) : null, expected_close_on: v.expected_close_on || null,
              probability_source: manual ? 'manual' : 'stage_default', ...(manual ? { probability_pct: Number(v.probability_pct) } : {}),
            }).eq('id', d.id).eq('org_id', orgId)
            if (error) return error.message
            reload()
            return null
          }} />
      )}
    </>
  )
}
