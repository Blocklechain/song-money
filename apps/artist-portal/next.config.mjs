/**
 * Next.js config for the Artist Portal (SPEC §2B).
 *
 * This surface is the artists-only promotion console — uploads, campaign
 * management and analytics. It is NOT gameplay and NOT the public leaderboards.
 *
 * `@songmoney/contracts` is a workspace package shipped as ESM + TS source; we
 * transpile it so route handlers / client components import the shared Zod
 * schemas and DTO types directly — contracts are the single source of truth
 * (SPEC §17), so client and server never drift.
 */
/** @type {import('next').NextConfig} */
const nextConfig = {
  reactStrictMode: true,
  transpilePackages: ["@songmoney/contracts"],
  // Artwork / cover previews are artist-uploaded assets served from R2/CDN.
  images: {
    remotePatterns: [{ protocol: "https", hostname: "**" }],
  },
  webpack: (config, { webpack, isServer }) => {
    // `@songmoney/contracts` is a universal package, but its barrel re-exports
    // `canonical.ts`, which `import`s `node:crypto` (server-only chart hashing).
    // The portal imports contract DTOs from CLIENT components (auth/session),
    // so webpack tries to bundle `node:crypto` for the browser and fails on the
    // `node:` scheme. The crypto path is never reached on the client, so for the
    // client bundle we rewrite `node:*` to the bare specifier and stub `crypto`
    // out. The server bundle keeps the real module. See README "rootLevelNeeds":
    // contracts should lazy-import crypto (or expose a browser-safe entry) so
    // this workaround can be removed.
    if (!isServer) {
      config.plugins.push(
        new webpack.NormalModuleReplacementPlugin(/^node:/, (resource) => {
          resource.request = resource.request.replace(/^node:/, "");
        }),
      );
      config.resolve.fallback = { ...config.resolve.fallback, crypto: false };
    }
    return config;
  },
  async headers() {
    return [
      {
        source: "/:path*",
        headers: [
          { key: "X-Content-Type-Options", value: "nosniff" },
          { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
          // The portal is an authenticated console, never a public index.
          { key: "X-Robots-Tag", value: "noindex, nofollow" },
        ],
      },
    ];
  },
};

export default nextConfig;
