import { parseCsv } from './csv'
import { toE164 } from './format'

/** One cleaned person (or company-only entry) from an Outlook export. */
export type ImportRow = {
  key: string
  line: number // spreadsheet row number of the first source row, header = 1
  first_name: string
  last_name: string
  job_title: string
  company: string
  emails: string[]
  phones: { e164: string; label: 'mobile' | 'office' | 'home' | 'fax' | 'other' }[]
  website: string
  address: { line1: string; city: string; state: string; postal_code: string } | null
  notes: string
  categories: string[]
  warnings: string[]
  mergedLines: number[] // other source rows folded into this one
}

// Outlook desktop (classic), new Outlook / Outlook.com and Google-style headers, lower-cased with spaces squeezed.
const ALIASES: Record<string, string[]> = {
  first: ['first name', 'given name'],
  middle: ['middle name', 'additional name'],
  last: ['last name', 'family name', 'surname'],
  full: ['name', 'display name', 'full name'],
  title: ['job title', 'title (job)', 'organization 1 - title', 'organization title'],
  company: ['company', 'organization', 'organization 1 - name', 'company name', 'organization name'],
  email: ['e-mail address', 'email address', 'e-mail', 'email', 'e-mail 1 - value', 'email 1', 'primary email', 'personal email', 'work email'],
  email2: ['e-mail 2 address', 'email 2 address', 'e-mail 2 - value', 'email 2'],
  email3: ['e-mail 3 address', 'email 3 address', 'e-mail 3 - value', 'email 3'],
  mobile: ['mobile phone', 'mobile', 'cell phone', 'phone 1 - value'],
  business: ['business phone', 'work phone', 'company main phone', 'business phone 2', 'phone 2 - value'],
  primary: ['primary phone', 'phone', 'other phone', 'assistant\'s phone'],
  home: ['home phone', 'home phone 2'],
  fax: ['business fax'],
  street: ['business street', 'business address', 'work address', 'business street 2'],
  city: ['business city', 'work city'],
  state: ['business state', 'work state'],
  zip: ['business postal code', 'work postal code', 'business zip'],
  web: ['web page', 'website', 'business web page', 'personal web page', 'website 1 - value'],
  notes: ['notes', 'note'],
  categories: ['categories', 'category', 'group membership', 'labels'],
}

const norm = (h: string) => h.toLowerCase().replace(/\s+/g, ' ').trim()
const EMAIL = /^[^@\s]+@[^@\s]+\.[^@\s]+$/
const STATES = new Set('AL AK AZ AR CA CO CT DE DC FL GA HI ID IL IN IA KS KY LA ME MD MA MI MN MS MO MT NE NV NH NJ NM NY NC ND OH OK OR PA RI SC SD TN TX UT VT VA WA WV WI WY PR'.split(' '))

/** Which of our fields each CSV column feeds. Columns may repeat (e.g. Business Phone and Business Phone 2). */
export function mapHeaders(headers: string[]) {
  const map: Record<string, number[]> = {}
  headers.forEach((h, i) => {
    const n = norm(h)
    for (const [field, names] of Object.entries(ALIASES)) {
      if (names.includes(n)) (map[field] ??= []).push(i)
    }
  })
  return map
}

const cap = (s: string) => {
  const t = s.trim().replace(/\s+/g, ' ')
  // Only fix names typed all upper or all lower case; leave McDonald, DeLuca and so on alone.
  if (t && (t === t.toUpperCase() || t === t.toLowerCase())) {
    return t.toLowerCase().replace(/(^|[\s'-])(\p{L})/gu, (_m, p, c) => p + c.toUpperCase())
  }
  return t
}

export function cleanRows(text: string): { rows: ImportRow[]; headers: string[]; mapped: string[]; total: number } {
  const table = parseCsv(text)
  if (table.length === 0) return { rows: [], headers: [], mapped: [], total: 0 }
  const headers = table[0]
  const map = mapHeaders(headers)
  const get = (r: string[], f: string) => (map[f] ?? []).map((i) => (r[i] ?? '').trim()).filter(Boolean)
  const one = (r: string[], f: string) => get(r, f)[0] ?? ''

  const out: ImportRow[] = []
  table.slice(1).forEach((r, idx) => {
    const warnings: string[] = []
    let first = cap(one(r, 'first'))
    let last = cap(one(r, 'last'))
    if (!first && !last) {
      const full = cap(one(r, 'full'))
      if (full && !full.includes('@')) {
        const parts = full.split(' ')
        last = parts.length > 1 ? parts.pop()! : ''
        first = parts.join(' ')
      }
    }
    const emails: string[] = []
    for (const e of [...get(r, 'email'), ...get(r, 'email2'), ...get(r, 'email3')]) {
      // Exchange contacts sometimes export as "Name (email@x.com)" or with an X.500 address.
      const m = e.match(/[^\s<>()"]+@[^\s<>()"]+\.[^\s<>()"]+/)
      const v = m?.[0].toLowerCase().replace(/[.,;]+$/, '')
      if (v && EMAIL.test(v)) { if (!emails.includes(v)) emails.push(v) } else if (!e.startsWith('/o=')) warnings.push(`Skipped email "${e}"`)
    }
    const phones: ImportRow['phones'] = []
    const addPhones = (vals: string[], label: ImportRow['phones'][number]['label']) => {
      for (const p of vals) {
        const e164 = toE164(p.replace(/\s*(x|ext\.?)\s*\d+$/i, ''))
        if (!e164) { warnings.push(`Skipped phone "${p}"`); continue }
        if (!phones.some((x) => x.e164 === e164)) phones.push({ e164, label })
      }
    }
    addPhones(get(r, 'mobile'), 'mobile')
    addPhones(get(r, 'business'), 'office')
    addPhones(get(r, 'primary'), 'other')
    addPhones(get(r, 'home'), 'home')
    addPhones(get(r, 'fax'), 'fax')

    const street = get(r, 'street').join(', ').replace(/\s*\n\s*/g, ', ')
    const state = one(r, 'state').toUpperCase()
    const zip = one(r, 'zip')
    const address = street ? {
      line1: street,
      city: cap(one(r, 'city')),
      state: STATES.has(state) ? state : state === 'NEW YORK' ? 'NY' : '',
      postal_code: /^\d{5}(-\d{4})?$/.test(zip) ? zip : '',
    } : null

    const company = one(r, 'company').trim()
    if (!first && !last && !company && emails.length === 0) return // blank or junk row
    if (!first && !last && !company) {
      // Email-only entry: use the mailbox name so the contact has a name.
      first = cap(emails[0].split('@')[0].replace(/[._]+/g, ' '))
      warnings.push('No name in Outlook, used the email address')
    }
    let web = one(r, 'web')
    if (web && !/^https?:\/\//i.test(web)) web = 'https://' + web
    out.push({
      key: '', line: idx + 2, first_name: first, last_name: last, job_title: one(r, 'title'), company, emails, phones,
      website: web, address, notes: one(r, 'notes'),
      categories: get(r, 'categories').flatMap((c) => c.split(/[;,]|:::/)).map((c) => c.replace(/^\*\s*/, '').trim()).filter(Boolean),
      warnings, mergedLines: [],
    })
  })
  return { rows: dedupeWithinFile(out), headers, mapped: Object.keys(map), total: table.length - 1 }
}

export const nameKey = (r: { first_name: string; last_name: string }) =>
  `${r.first_name} ${r.last_name}`.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim()

/** Folds rows that are the same person: same email, or same name with the same phone or company. */
export function dedupeWithinFile(rows: ImportRow[]): ImportRow[] {
  const kept: ImportRow[] = []
  const byEmail = new Map<string, ImportRow>()
  const byNameExtra = new Map<string, ImportRow>()
  for (const r of rows) {
    const nk = nameKey(r)
    const keys = [...r.phones.map((p) => `${nk}|${p.e164}`), r.company ? `${nk}|${r.company.toLowerCase()}` : ''].filter((k) => nk && k)
    const hit = r.emails.map((e) => byEmail.get(e)).find(Boolean) ?? keys.map((k) => byNameExtra.get(k)).find(Boolean)
    if (hit) {
      for (const e of r.emails) if (!hit.emails.includes(e)) hit.emails.push(e)
      for (const p of r.phones) if (!hit.phones.some((x) => x.e164 === p.e164)) hit.phones.push(p)
      for (const c of r.categories) if (!hit.categories.includes(c)) hit.categories.push(c)
      hit.job_title ||= r.job_title
      hit.company ||= r.company
      hit.website ||= r.website
      hit.address ??= r.address
      if (r.notes && !hit.notes.includes(r.notes)) hit.notes = [hit.notes, r.notes].filter(Boolean).join('\n\n')
      hit.mergedLines.push(r.line)
      r.emails.forEach((e) => byEmail.set(e, hit))
      continue
    }
    r.key = `row${r.line}`
    kept.push(r)
    r.emails.forEach((e) => byEmail.set(e, r))
    keys.forEach((k) => byNameExtra.set(k, r))
  }
  return kept
}

const ROLE_WORDS: [RegExp, string][] = [
  [/prospective tenant|prospect tenant|tenant prospect/i, 'prospective_tenant'],
  [/property manag|\bpm\b/i, 'property_manager'],
  [/landlord|\bll\b/i, 'landlord'],
  [/tenant|retailer/i, 'tenant'],
  [/owner/i, 'property_owner'],
  [/buyer/i, 'buyer'],
  [/seller/i, 'seller'],
  [/investor/i, 'investor'],
  [/broker/i, 'broker'],
  [/developer/i, 'developer'],
  [/attorney|lawyer|counsel/i, 'attorney'],
  [/lender|bank/i, 'lender'],
  [/referral/i, 'referral_partner'],
]

/** Suggests a CRM role from Outlook categories, then from the job title. */
export function guessRole(r: ImportRow): string {
  for (const c of r.categories) for (const [re, code] of ROLE_WORDS) if (re.test(c)) return code
  for (const [re, code] of ROLE_WORDS) if (re.test(r.job_title) && !/owner/i.test(r.job_title)) return code
  return ''
}
