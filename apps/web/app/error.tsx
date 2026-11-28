'use client'

import { ResourceState } from '@/components/workspace/resource-state'
import { Button } from '@/components/ui/button'

export default function ErrorPage({ reset }: { error: Error & { digest?: string }; reset: () => void }) {
  return <main className="mx-auto max-w-3xl p-6"><ResourceState kind="error" action={<Button onClick={reset}>Try again</Button>} /></main>
}
