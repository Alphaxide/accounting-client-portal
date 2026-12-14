export type PlatformBranding = {
  name: string
  logo: string | null
  support_email: string | null
  support_phone: string | null
  revision: number
}

export const defaultBranding: PlatformBranding = {
  name: 'Ledgerly',
  logo: null,
  support_email: null,
  support_phone: null,
  revision: 0,
}

export const brandLogoMaxBytes = 128 * 1024
export const brandLogoTypes = ['image/png', 'image/jpeg', 'image/webp']
