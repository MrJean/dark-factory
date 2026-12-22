import type { NextConfig } from "next";

// Static export for GitHub Pages. The deploy workflow sets PAGES_BASE_PATH to "/<repo-name>";
// locally it is empty so `npm run dev` serves from "/".
// (On Netlify later, leave PAGES_BASE_PATH unset and publish ./out.)
const basePath = process.env.PAGES_BASE_PATH ?? "";

const nextConfig: NextConfig = {
  output: "export",
  basePath,
  trailingSlash: true,
  images: { unoptimized: true },
};

export default nextConfig;
