import type { Session } from '@supabase/supabase-js'
import { createContext, useContext, useEffect, useState, type ReactNode } from 'react'
import { supabase } from './supabase'

export type Org = { id: string; name: string; role: string }
export type Member = { user_id: string; role: string; name: string }

type Ctx = {
  session: Session | null
  loading: boolean
  orgs: Org[]
  org: Org | null
  members: Member[]
  setOrgId: (id: string) => void
  signOut: () => Promise<void>
}

const SessionContext = createContext<Ctx | null>(null)

export function SessionProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null)
  const [loading, setLoading] = useState(true)
  const [orgs, setOrgs] = useState<Org[]>([])
  const [orgId, setOrgId] = useState<string | null>(() => localStorage.getItem('orgId'))
  const [members, setMembers] = useState<Member[]>([])

  useEffect(() => {
    supabase.auth.getSession().then(({ data }) => {
      setSession(data.session)
      if (!data.session) setLoading(false)
    })
    const { data } = supabase.auth.onAuthStateChange((_e, s) => setSession(s))
    return () => data.subscription.unsubscribe()
  }, [])

  const userId = session?.user.id
  useEffect(() => {
    if (!userId) { setOrgs([]); return }
    setLoading(true)
    supabase
      .from('organization_members')
      .select('role, status, organizations(id, name)')
      .eq('user_id', userId)
      .eq('status', 'active')
      .then(({ data }) => {
        const list = (data ?? []).flatMap((m: any) =>
          m.organizations ? [{ id: m.organizations.id, name: m.organizations.name, role: m.role }] : [])
        setOrgs(list)
        setLoading(false)
      })
  }, [userId])

  const org = orgs.find((o) => o.id === orgId) ?? orgs[0] ?? null

  useEffect(() => {
    if (!org) { setMembers([]); return }
    supabase
      .from('organization_members')
      .select('user_id, role')
      .eq('org_id', org.id)
      .eq('status', 'active')
      .then(async ({ data }) => {
        const ids = (data ?? []).map((m) => m.user_id)
        const { data: profiles } = ids.length
          ? await supabase.from('profiles').select('id, full_name, email').in('id', ids)
          : { data: [] as any[] }
        setMembers((data ?? []).map((m) => {
          const p = profiles?.find((x: any) => x.id === m.user_id)
          return { user_id: m.user_id, role: m.role, name: p?.full_name || p?.email || m.role }
        }))
      })
  }, [org?.id])

  const value: Ctx = {
    session, loading, orgs, org, members,
    setOrgId: (id) => { localStorage.setItem('orgId', id); setOrgId(id) },
    signOut: async () => { await supabase.auth.signOut(); setOrgs([]) },
  }
  return <SessionContext.Provider value={value}>{children}</SessionContext.Provider>
}

export function useSession() {
  const ctx = useContext(SessionContext)
  if (!ctx) throw new Error('useSession outside provider')
  return ctx
}

/** The current organization. Only used inside pages that render after sign-in. */
export function useOrg() {
  const { org, members, session } = useSession()
  return { org: org!, orgId: org!.id, members, userId: session!.user.id }
}
