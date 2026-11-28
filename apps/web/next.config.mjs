import { readConnectedEnvironment, readWebEnvironment } from './lib/environment.mjs'

if (readWebEnvironment(process.env).mode === 'connected') readConnectedEnvironment(process.env)

/** @type {import('next').NextConfig} */
const nextConfig = {
  images: {
    unoptimized: true,
  },
}

export default nextConfig
