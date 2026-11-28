import { redirect } from 'next/navigation'
import DemoWorkspace from '@/components/demo/workspace'

export default function Page() {
  if (process.env.NEXT_PUBLIC_APP_MODE === 'connected') redirect('/workspaces')
  return <DemoWorkspace />
}
