'use client'

import { createContext, useContext, type ReactNode } from 'react'
import { defaultBranding, type PlatformBranding } from '@/lib/platform-branding'

const PlatformBrandingContext = createContext(defaultBranding)

export function PlatformBrandingProvider({ branding, children }: { branding: PlatformBranding; children: ReactNode }) {
  return <PlatformBrandingContext value={branding}>{children}</PlatformBrandingContext>
}

export function usePlatformBranding() {
  return useContext(PlatformBrandingContext)
}

export function BrandIdentity({ name, logo, className = '' }: Pick<PlatformBranding, 'name' | 'logo'> & { className?: string }) {
  return <span className={'inline-flex min-w-0 items-center gap-2.5 ' + className}>
    {logo
      ? <img src={logo} alt="" className="size-9 shrink-0 rounded-md bg-white object-contain" />
      : <span aria-hidden="true" className="grid size-9 shrink-0 place-items-center rounded-lg bg-[#14a800] text-sm font-bold text-white">
        {Array.from(name)[0]?.toLocaleUpperCase()}
      </span>}
    <span className="min-w-0 truncate font-semibold tracking-tight" title={name}>{name}</span>
  </span>
}

export function SupportContact({ branding }: { branding: PlatformBranding }) {
  const { support_email: email, support_phone: phone } = branding
  if (!email && !phone) return null

  return <section className="space-y-1 border-t border-[#eeeeea] pt-4 text-xs">
    <h3 className="font-semibold">Platform support</h3>
    {email && <a className="block w-fit break-all text-[#168708] underline" href={'mailto:' + encodeURIComponent(email).replace('%40', '@')}>{email}</a>}
    {phone && <a className="block w-fit text-[#168708] underline" href={'tel:' + phone.replace(/[^+0-9]/g, '')}>{phone}</a>}
  </section>
}
