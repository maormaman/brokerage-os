import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { parseCsv } from '../src/lib/csv'
import { cleanRows, guessRole } from '../src/lib/outlook'

const sample = readFileSync(new URL('./fixtures/outlook-sample.csv', import.meta.url), 'utf8')

describe('parseCsv', () => {
  it('handles quotes, commas, newlines and BOM', () => {
    expect(parseCsv('\uFEFFa,"b,c","d ""e"""\r\n1,"two\nlines",3\n')).toEqual([['a', 'b,c', 'd "e"'], ['1', 'two\nlines', '3']])
  })
})

describe('cleanRows with a classic Outlook export', () => {
  const { rows, total } = cleanRows(sample)
  const by = (last: string) => rows.find((r) => r.last_name.startsWith(last))!

  it('reads every data row and merges the repeated Kevin card', () => {
    expect(total).toBe(8)
    expect(rows).toHaveLength(7)
    const kevin = by("O'Neill")
    expect(kevin.first_name).toBe('Kevin')
    expect(kevin.mergedLines).toEqual([4])
    expect(kevin.emails).toEqual(['kevin.oneill@example.test', 'k.oneill@example.test'])
    expect(kevin.phones.map((p) => p.e164)).toEqual(['+16465550150'])
    expect(kevin.categories).toEqual(['Tenants', 'Prospects'])
    expect(kevin.notes).toContain('Second Outlook card')
  })

  it('cleans phones, addresses and websites', () => {
    const rosa = by('Delgado')
    expect(rosa.phones).toEqual([{ e164: '+19175550142', label: 'mobile' }, { e164: '+17185550141', label: 'office' }])
    expect(rosa.address).toEqual({ line1: '88 Atlantic Ave (sample)', city: 'Brooklyn', state: 'NY', postal_code: '11201' })
    expect(rosa.website).toBe('https://atlanticterrace.example.test')
    const mei = by('Tanaka')
    expect(mei.phones.map((p) => p.e164)).toEqual(['+12125550160', '+12125550199'])
    expect(mei.address).toEqual({ line1: '1 Liberty Plaza (sample), Floor 30', city: 'New York', state: 'NY', postal_code: '10006' })
  })

  it('keeps company-only rows, names email-only rows and warns on bad values', () => {
    const pharmacy = rows.find((r) => r.company.startsWith('Queens Corner'))!
    expect(pharmacy.first_name + pharmacy.last_name).toBe('')
    const emailOnly = rows.find((r) => r.emails[0] === 'newcontact.sample@example.test')!
    expect(emailOnly.first_name).toBe('Newcontact Sample')
    const sam = by('Brooks')
    expect(sam.emails).toEqual([])
    expect(sam.phones).toEqual([])
    expect(sam.warnings).toEqual(['Skipped email "not-an-email"', 'Skipped phone "555-0123"'])
  })

  it('suggests roles from categories and titles', () => {
    expect(guessRole(by('Delgado'))).toBe('landlord')
    expect(guessRole(by("O'Neill"))).toBe('tenant')
    expect(guessRole(by('Tanaka'))).toBe('attorney')
    expect(guessRole(by('Brooks'))).toBe('broker')
  })
})
