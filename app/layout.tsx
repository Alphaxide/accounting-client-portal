import { Analytics } from '@vercel/analytics/next'
import type { Metadata, Viewport } from 'next'
import { cache } from 'react'
import { PlatformBrandingProvider } from '@/components/platform-branding'
import { defaultBranding, type PlatformBranding } from '@/lib/platform-branding'
import { fetchPlatformBranding } from '@/lib/platform-branding-server'
import './globals.css'

const readBranding = cache(async (): Promise<PlatformBranding> => {
  try {
    const response = await fetchPlatformBranding()
    if (response.ok) return await response.json() ?? defaultBranding
  } catch {
    // Sign-in remains available during a branding service outage.
  }
  return defaultBranding
})

export async function generateMetadata(): Promise<Metadata> {
  const branding = await readBranding()
  return {
    title: branding.name + ' — Client and firm portal',
    description: 'Manage client documents, requests, and deadlines.',
    generator: 'v0.app',
    ...(branding.logo ? { icons: { icon: branding.logo } } : {}),
  }
}

export const viewport: Viewport = {
  colorScheme: 'light',
  themeColor: '#f7f7f5',
  width: 'device-width',
  initialScale: 1,
}

export default async function RootLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  const branding = await readBranding()
  return (
    <html lang="en" className="bg-[#f7f7f5]">
      <body>
        <PlatformBrandingProvider branding={branding}>{children}</PlatformBrandingProvider>
        {process.env.NODE_ENV === 'production' && <Analytics />}
      </body>
    </html>
  )
}
