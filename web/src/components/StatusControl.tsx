import { useState } from 'react'
import { supabase } from '../lib/supabase'
import { label } from '../lib/format'

/** Changes a status through the change_status RPC so history and business rules apply. */
export function StatusControl({ entity, id, value, options, onChanged }: {
  entity: 'lead' | 'listing' | 'space' | 'property' | 'requirement' | 'deal' | 'commission'
  id: string
  value: string
  options: readonly string[]
  onChanged: () => void
}) {
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  return (
    <span className="status-control">
      <select
        value={value}
        disabled={busy}
        aria-label="Status"
        onClick={(e) => e.stopPropagation()}
        onChange={async (e) => {
          const next = e.target.value
          let reason: string | null = null
          if (next === 'lost' || next === 'withdrawn' || next === 'closed') {
            reason = window.prompt(`Reason for marking it ${label(next).toLowerCase()}?`) || null
          }
          setBusy(true)
          setError(null)
          const { error } = await supabase.rpc('change_status', { p_entity: entity, p_id: id, p_status: next, p_reason: reason })
          setBusy(false)
          if (error) setError(error.message)
          else onChanged()
        }}
      >
        {options.map((o) => <option key={o} value={o}>{label(o)}</option>)}
      </select>
      {error && <span className="error small">{error}</span>}
    </span>
  )
}
