import { useCallback, useEffect, useState } from 'react'

/** Runs an async loader and re-runs it when deps change or reload() is called. */
export function useData<T>(load: () => PromiseLike<{ data: T | null; error: { message: string } | null }>, deps: unknown[]) {
  const [data, setData] = useState<T | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [loading, setLoading] = useState(true)
  const [tick, setTick] = useState(0)
  useEffect(() => {
    let live = true
    setLoading(true)
    Promise.resolve(load()).then(({ data, error }) => {
      if (!live) return
      setData(data)
      setError(error?.message ?? null)
      setLoading(false)
    })
    return () => { live = false }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [...deps, tick])
  const reload = useCallback(() => setTick((t) => t + 1), [])
  return { data, error, loading, reload }
}
