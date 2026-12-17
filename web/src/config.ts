// Public client settings. The publishable key is safe to ship in a browser app:
// every table is protected by row level security, so a signed-in user only sees their own organization.
export const SUPABASE_URL = import.meta.env.VITE_SUPABASE_URL ?? 'https://noulmvjazjvcdtpktlzi.supabase.co'
export const SUPABASE_KEY = import.meta.env.VITE_SUPABASE_KEY ?? 'sb_publishable_82Bry_xW4QTbunTKxgTmFQ_5i6R7mj2'

// Shared demo account. It belongs only to the synthetic "Demo Brokerage" organization,
// so anyone who signs in with it sees fictional data and nothing else. Never put real clients in it.
export const DEMO_EMAIL = import.meta.env.VITE_DEMO_EMAIL ?? 'demo.owner@example.test'
export const DEMO_PASSWORD = import.meta.env.VITE_DEMO_PASSWORD ?? 'demo-yMCQ9gKBYn-D5yY-'
