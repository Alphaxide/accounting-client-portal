import Link from 'next/link'
import { ResourceState } from '@/components/workspace/resource-state'

export default function NotFound() {
  return <main className="mx-auto max-w-3xl p-6"><ResourceState kind="empty" title="Page not found" description="This page may have moved or the address may be incorrect." action={<Link className="text-sm font-semibold underline" href="/">Return to workspace</Link>} /></main>
}
