import { Link } from 'react-router-dom'
import { supabase } from '../lib/supabase'
import { useData } from '../lib/useData'
import { useOrg } from '../lib/session'
import { date, label, money } from '../lib/format'
import { Loading, PageHead, Stat } from '../components/ui'

export function Dashboard() {
  const { orgId, org } = useOrg()
  const { data, error, loading } = useData(async () => {
    const q = (v: string, cols = '*') => supabase.from(v).select(cols).eq('org_id', orgId)
    const [pipe, recv, listings, expiring, milestones, followups, showings, reqs] = await Promise.all([
      q('v_deal_pipeline'), q('v_commission_receivables'), q('v_active_listings', 'id, total_available_sf'),
      q('v_expiring_listings').order('next_expiry').limit(6), q('v_upcoming_milestones').order('due_on').limit(6),
      q('v_overdue_follow_ups').order('due_at').limit(8), q('v_upcoming_showings').order('scheduled_at').limit(6),
      q('v_active_requirements', 'id'),
    ])
    const err = [pipe, recv, listings, expiring, milestones, followups, showings, reqs].find((r) => r.error)?.error ?? null
    return {
      error: err,
      data: {
        pipe: (pipe.data ?? []) as any[], recv: (recv.data ?? []) as any[], listings: (listings.data ?? []) as any[],
        expiring: (expiring.data ?? []) as any[], milestones: (milestones.data ?? []) as any[],
        followups: (followups.data ?? []) as any[], showings: (showings.data ?? []) as any[], reqs: reqs.data?.length ?? 0,
      },
    }
  }, [orgId])

  if (!data) return <><PageHead title="Dashboard" /><Loading error={error} loading={loading} /></>
  const open = data.pipe.filter((p) => !['closed', 'lost'].includes(p.stage))
  const openDeals = open.reduce((s, p) => s + Number(p.deals), 0)
  const est = open.reduce((s, p) => s + Number(p.estimated_commission ?? 0), 0)
  const weighted = open.reduce((s, p) => s + Number(p.weighted_commission ?? 0), 0)
  const outstanding = data.recv.reduce((s, r) => s + Number(r.outstanding ?? 0), 0)
  const availSf = data.listings.reduce((s, l) => s + Number(l.total_available_sf ?? 0), 0)
  const maxStage = Math.max(1, ...open.map((p) => Number(p.estimated_commission ?? 0)))

  return (
    <>
      <PageHead title={`${money(weighted)} weighted pipeline`} sub={`${org.name} · ${openDeals} open deals worth ${money(est)} in estimated commission`} />
      <div className="stats">
        <Stat k="Open deals" v={openDeals} />
        <Stat k="Commission owed to you" v={money(outstanding)} note={`${data.recv.filter((r) => r.overdue).length} overdue`} />
        <Stat k="Active listings" v={data.listings.length} note={`${availSf.toLocaleString()} SF available`} />
        <Stat k="Active tenant requirements" v={data.reqs} />
      </div>

      <section className="panel">
        <h3><Link to="/deals">Pipeline by stage</Link></h3>
        <div className="bars">
          {open.sort((a, b) => b.estimated_commission - a.estimated_commission).map((p) => (
            <div key={p.stage} className="bar">
              <span className="bl">{label(p.stage)} <em>{p.deals}</em></span>
              <span className="track"><span style={{ width: `${(100 * Number(p.estimated_commission ?? 0)) / maxStage}%` }} /></span>
              <span className="bv">{money(p.estimated_commission)}</span>
            </div>
          ))}
        </div>
      </section>

      <div className="cols">
        <section className="panel">
          <h3>Overdue follow-ups</h3>
          <ul className="list">
            {data.followups.map((f) => (
              <li key={f.kind + f.id}>
                {f.kind === 'contact' ? <Link to={`/contacts/${f.id}`}>{f.label}</Link> : <span>{f.label}</span>}
                <span className="muted">{label(f.kind)} · due {date(f.due_at)}</span>
              </li>
            ))}
            {data.followups.length === 0 && <li className="muted">You're all caught up.</li>}
          </ul>
        </section>
        <section className="panel">
          <h3>Deal milestones coming up</h3>
          <ul className="list">
            {data.milestones.map((m) => (
              <li key={m.id}>
                <Link to={`/deals/${m.deal_id}`}>{m.title}</Link>
                <span className="muted">{m.deal_name} · {date(m.due_on)} ({m.days_left} days)</span>
              </li>
            ))}
            {data.milestones.length === 0 && <li className="muted">No milestones due.</li>}
          </ul>
        </section>
        <section className="panel">
          <h3>Listings expiring</h3>
          <ul className="list">
            {data.expiring.map((l) => (
              <li key={l.listing_id}>
                <Link to={`/listings/${l.listing_id}`}>{l.title}</Link>
                <span className="muted">{date(l.next_expiry)} ({l.days_left} days)</span>
              </li>
            ))}
            {data.expiring.length === 0 && <li className="muted">No listings expiring soon.</li>}
          </ul>
        </section>
        <section className="panel">
          <h3>Upcoming showings</h3>
          <ul className="list">
            {data.showings.map((s) => (
              <li key={s.id}>
                <Link to={`/listings/${s.listing_id}`}>{s.listing_title}{s.suite ? `, ${s.suite}` : ''}</Link>
                <span className="muted">{date(s.scheduled_at)} · {[s.contact_name, s.company_name].filter(Boolean).join(', ')}</span>
              </li>
            ))}
            {data.showings.length === 0 && <li className="muted">No showings scheduled.</li>}
          </ul>
        </section>
        <section className="panel">
          <h3>Commissions receivable</h3>
          <ul className="list">
            {data.recv.map((r) => (
              <li key={r.commission_id}>
                <Link to={`/deals/${r.deal_id}`}>{r.deal_name}</Link>
                <span className={r.overdue ? 'error' : 'muted'}>{money(r.outstanding)} outstanding · {label(r.status)}{r.due_on ? ` · due ${date(r.due_on)}` : ''}</span>
              </li>
            ))}
            {data.recv.length === 0 && <li className="muted">Nothing outstanding.</li>}
          </ul>
        </section>
      </div>
    </>
  )
}
