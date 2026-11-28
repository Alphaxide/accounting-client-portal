import { ResourceState } from '@/components/workspace/resource-state'

export default function Loading() {
  return <main className="mx-auto max-w-3xl p-6"><ResourceState kind="loading" /></main>
}
