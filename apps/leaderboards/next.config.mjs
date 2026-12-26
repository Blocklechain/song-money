/**
 * Next.js config for the public leaderboards website (SPEC §2C).
 *
 * `@songmoney/contracts` is a workspace package shipped as ESM + TS source; we
 * transpile it so the App Router server components can import the shared Zod
 * schemas / DTO types directly (contracts are the source of truth — SPEC §17).
 */
/** @type {import('next').NextConfig} */
const nextConfig = {
  reactStrictMode: true,
  transpilePackages: ["@songmoney/contracts"],
  // Public leaderboard images come from artist-uploaded cover art on R2/CDN;
  // in dev/fixtures mode there are none. Keep remote patterns permissive here
  // and lock down per-deploy via env if ever needed.
  images: {
    remotePatterns: [{ protocol: "https", hostname: "**" }],
  },
  async headers() {
    return [
      {
        source: "/:path*",
        headers: [
          { key: "X-Content-Type-Options", value: "nosniff" },
          { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
        ],
      },
    ];
  },
};

export default nextConfig;
