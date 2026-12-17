import { HashRouter, NavLink, Navigate, Route, Routes } from 'react-router-dom'
import { useState } from 'react'
import { SessionProvider, useSession } from './lib/session'
import { Login } from './pages/Login'
import { Dashboard } from './pages/Dashboard'
import { Contacts, ContactDetail } from './pages/Contacts'
import { Companies, CompanyDetail } from './pages/Companies'
import { Properties, PropertyDetail } from './pages/Properties'
import { Listings, ListingDetail } from './pages/Listings'
import { Requirements, RequirementDetail } from './pages/Requirements'
import { Deals, DealDetail } from './pages/Deals'
import { Import } from './pages/Import'

const NAV = [
  ['/', 'Dashboard'],
  ['/deals', 'Deal pipeline'],
  ['/listings', 'Listings'],
  ['/properties', 'Properties'],
  ['/requirements', 'Tenant requirements'],
  ['/contacts', 'Contacts'],
  ['/companies', 'Companies'],
  ['/import', 'Import from Outlook'],
] as const

function Shell() {
  const { session, loading, org, orgs, setOrgId, signOut } = useSession()
  const [open, setOpen] = useState(false)
  if (!session) return <Login />
  if (loading) return <p className="muted pad">Loading…</p>
  if (!org) {
    return (
      <div className="pad">
        <h1>No organization yet</h1>
        <p>You are signed in as {session.user.email}, but this account is not a member of any brokerage organization yet.</p>
        <button onClick={signOut}>Sign out</button>
      </div>
    )
  }
  return (
    <div className={`app ${open ? 'nav-open' : ''}`}>
      <aside className="side">
        <div className="brand">Brokerage OS</div>
        {orgs.length > 1 ? (
          <select className="orgpick" value={org.id} onChange={(e) => setOrgId(e.target.value)} aria-label="Organization">
            {orgs.map((o) => <option key={o.id} value={o.id}>{o.name}</option>)}
          </select>
        ) : <div className="orgname">{org.name}</div>}
        <nav onClick={() => setOpen(false)}>
          {NAV.map(([to, text]) => <NavLink key={to} to={to} end={to === '/'}>{text}</NavLink>)}
        </nav>
        <div className="me">
          <div className="small">{session.user.email}</div>
          <div className="small muted">{org.role}</div>
          <button className="ghost small" onClick={signOut}>Sign out</button>
        </div>
      </aside>
      <button className="menu" onClick={() => setOpen(!open)} aria-label="Menu">☰</button>
      <main>
        <Routes>
          <Route path="/" element={<Dashboard />} />
          <Route path="/deals" element={<Deals />} />
          <Route path="/deals/:id" element={<DealDetail />} />
          <Route path="/listings" element={<Listings />} />
          <Route path="/listings/:id" element={<ListingDetail />} />
          <Route path="/properties" element={<Properties />} />
          <Route path="/properties/:id" element={<PropertyDetail />} />
          <Route path="/requirements" element={<Requirements />} />
          <Route path="/requirements/:id" element={<RequirementDetail />} />
          <Route path="/contacts" element={<Contacts />} />
          <Route path="/contacts/:id" element={<ContactDetail />} />
          <Route path="/companies" element={<Companies />} />
          <Route path="/companies/:id" element={<CompanyDetail />} />
          <Route path="/import" element={<Import />} />
          <Route path="*" element={<Navigate to="/" />} />
        </Routes>
      </main>
    </div>
  )
}

export default function App() {
  return (
    <SessionProvider>
      <HashRouter>
        <Shell />
      </HashRouter>
    </SessionProvider>
  )
}
