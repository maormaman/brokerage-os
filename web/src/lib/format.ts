export const label = (s?: string | null) =>
  s ? s.replace(/_/g, ' ').replace(/^./, (c) => c.toUpperCase()).replace(/\bloi\b/gi, 'LOI').replace(/\bnnn\b/gi, 'NNN') : ''

export const money = (n?: number | null, cur = 'USD') =>
  n == null ? '' : new Intl.NumberFormat('en-US', { style: 'currency', currency: cur || 'USD', maximumFractionDigits: 0 }).format(n)

export const num = (n?: number | null) => (n == null ? '' : new Intl.NumberFormat('en-US').format(n))

export const sf = (n?: number | null) => (n == null ? '' : `${num(n)}\u00a0SF`)

const RENT_BASIS: Record<string, string> = { per_sf_year: '/SF/yr', per_sf_month: '/SF/mo', per_month: '/mo', per_year: '/yr' }
export const rent = (n?: number | null, basis?: string | null) =>
  n == null ? '' : `${money(n)}${basis ? RENT_BASIS[basis] ?? '' : ''}`

export const date = (d?: string | null) => {
  if (!d) return ''
  const dt = d.length === 10 ? new Date(d + 'T00:00:00') : new Date(d)
  return dt.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' })
}

export const phone = (e164?: string | null) => {
  if (!e164) return ''
  const m = e164.match(/^\+1(\d{3})(\d{3})(\d{4})$/)
  return m ? `(${m[1]}) ${m[2]}-${m[3]}` : e164
}

/** Turns "(212) 555-0101" or "2125550101" into +12125550101. Returns null when it cannot. */
export const toE164 = (s: string) => {
  const d = s.replace(/[^\d+]/g, '')
  if (/^\+[1-9]\d{7,14}$/.test(d)) return d
  const digits = d.replace(/\D/g, '')
  if (digits.length === 10) return '+1' + digits
  if (digits.length === 11 && digits.startsWith('1')) return '+' + digits
  return null
}

export const ENUMS = {
  deal_stage: ['opportunity_identified', 'qualified', 'requirements_confirmed', 'properties_presented', 'showing_scheduled', 'negotiation', 'loi_submitted', 'loi_accepted', 'due_diligence', 'contract_negotiation', 'executed', 'commission_pending', 'closed', 'lost', 'on_hold'],
  deal_type: ['lease', 'sale', 'renewal', 'expansion', 'sublease'],
  deal_representation: ['landlord', 'tenant', 'buyer', 'seller', 'dual'],
  listing_status: ['draft', 'pending_agreement', 'active', 'marketing', 'under_negotiation', 'under_loi', 'under_contract', 'leased', 'sold', 'expired', 'withdrawn'],
  listing_transaction_type: ['lease', 'sale'],
  requirement_status: ['draft', 'active', 'searching', 'touring', 'negotiating', 'fulfilled', 'paused', 'closed'],
  requirement_transaction: ['lease', 'purchase'],
  space_status: ['unknown', 'available', 'coming_available', 'occupied', 'under_negotiation', 'under_loi', 'under_lease', 'leased', 'off_market'],
  property_status: ['active', 'off_market', 'under_redevelopment', 'under_construction', 'demolished', 'unknown'],
  rent_basis: ['per_sf_year', 'per_sf_month', 'per_month', 'per_year'],
  activity_type: ['note', 'call', 'meeting', 'email', 'text_message', 'site_visit', 'showing', 'other'],
} as const
