import { redirect } from 'next/navigation'

export default async function Recover({ searchParams }: { searchParams: Promise<{ mode?: string }> }) {
  redirect('/?mode=' + ((await searchParams).mode === 'invite' ? 'invite' : 'recovery'))
}
