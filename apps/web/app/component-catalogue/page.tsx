import Link from 'next/link'
import { Files } from 'lucide-react'
import { Button } from '@/components/ui/button'
import { StatusBadge, PriorityBadge, MiniStat } from '@/components/workspace/summary'
import { ResourceState } from '@/components/workspace/resource-state'

export default function ComponentCatalogue() {
  return (
    <main className="mx-auto max-w-5xl space-y-8 p-6 text-[#353530]">
      <header>
        <Link href="/" className="text-sm underline">Return to workspace</Link>
        <h1 className="mt-4 text-2xl font-semibold">Ledgerly component catalogue</h1>
        <p className="mt-2 text-sm text-[#62625d]">Shared interface patterns for the CMS foundation. All examples use sample data.</p>
      </header>
      <section className="space-y-3" aria-label="Buttons">
        <h2 className="text-lg font-semibold">Buttons</h2>
        <div className="flex flex-wrap gap-3"><Button>Primary</Button><Button variant="outline">Secondary</Button><Button disabled>Unavailable</Button></div>
      </section>
      <section className="space-y-3" aria-label="Badges">
        <h2 className="text-lg font-semibold">Status and priority</h2>
        <div className="flex flex-wrap gap-3">{['Approved', 'Pending review', 'Rejected', 'Missing', 'Overdue', 'Complete'].map(label => <StatusBadge key={label} label={label} />)}</div>
        <div className="flex gap-3">{['High', 'Medium', 'Low'].map(label => <PriorityBadge key={label} label={label} />)}</div>
      </section>
      <MiniStat label="Documents" value="12" detail="Sample workspace" icon={Files} />
      <section className="space-y-3" aria-label="Resource states">
        <h2 className="text-lg font-semibold">Resource states</h2>
        {(['loading', 'empty', 'error', 'offline', 'denied'] as const).map(kind => <ResourceState key={kind} kind={kind} />)}
      </section>
    </main>
  )
}
