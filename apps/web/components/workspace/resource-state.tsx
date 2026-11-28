import type { ReactNode } from 'react'

type ResourceStateProps = {
  kind: 'loading' | 'empty' | 'error' | 'offline' | 'denied'
  title?: string
  description?: string
  action?: ReactNode
}

const defaults = {
  loading: ['Loading workspace', 'Please wait while the workspace loads.'],
  empty: ['No records yet', 'Records will appear here when they are available.'],
  error: ['Unable to load this page', 'Try again. If the issue continues, contact your workspace administrator.'],
  offline: ['You are offline', 'Reconnect before submitting changes.'],
  denied: ['Access unavailable', 'Your current workspace permissions do not include this content.'],
} as const

export function ResourceState({ kind, title, description, action }: ResourceStateProps) {
  return (
    <section
      className="rounded-xl border border-[#e5e5df] bg-white p-6 text-[#353530]"
      role={kind === 'error' ? 'alert' : 'status'}
      aria-busy={kind === 'loading'}
    >
      <h2 className="text-base font-semibold">{title ?? defaults[kind][0]}</h2>
      <p className="mt-2 text-sm text-[#62625d]">{description ?? defaults[kind][1]}</p>
      {kind === 'loading' && <div aria-hidden="true" className="mt-5 h-16 animate-pulse rounded-lg bg-[#f1f1ed]" />}
      {action && <div className="mt-4">{action}</div>}
    </section>
  )
}
