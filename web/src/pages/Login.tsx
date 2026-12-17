import { useState } from 'react'
import { supabase } from '../lib/supabase'
import { DEMO_EMAIL, DEMO_PASSWORD } from '../config'

export function Login() {
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)

  async function signIn(e: string, p: string) {
    setBusy(true)
    setError(null)
    const { error } = await supabase.auth.signInWithPassword({ email: e, password: p })
    setBusy(false)
    if (error) setError(error.message)
  }

  return (
    <div className="login">
      <div className="login-art" aria-hidden="true">
        <div className="storefronts">
          {['FOR LEASE', '2,400 SF', 'RETAIL', 'AVAILABLE', 'CORNER'].map((t, i) => (
            <div key={i} className="store"><div className="awning" /><div className="window"><span>{t}</span></div><div className="door" /></div>
          ))}
        </div>
      </div>
      <div className="login-card">
        <h1>Brokerage OS</h1>
        <p className="sub">Retail leasing CRM for New York City: contacts, properties, listings, tenant requirements and your deal pipeline.</p>
        <button className="demo" disabled={busy} onClick={() => signIn(DEMO_EMAIL, DEMO_PASSWORD)}>
          Try the demo
        </button>
        <p className="muted small">The demo uses a fictional brokerage with made-up NYC data.</p>
        <div className="or"><span>or sign in</span></div>
        <form onSubmit={(e) => { e.preventDefault(); signIn(email, password) }}>
          <label><span>Email</span><input type="email" autoComplete="email" value={email} onChange={(e) => setEmail(e.target.value)} required /></label>
          <label><span>Password</span><input type="password" autoComplete="current-password" value={password} onChange={(e) => setPassword(e.target.value)} required /></label>
          <button disabled={busy}>{busy ? 'Signing in…' : 'Sign in'}</button>
        </form>
        {error && <p className="error">{error}</p>}
      </div>
    </div>
  )
}
