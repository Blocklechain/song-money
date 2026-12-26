/**
 * Folder-based route auto-loader (SPEC §17: module-per-folder API). Scans
 * `src/modules/<name>/` and mounts each module's default-exported Hono router
 * at `/<name>`. Agents add ONLY their own `src/modules/<name>/` folder; no
 * central registry edit is required. See `src/modules/README.md`.
 */
import { readdir } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import type { Hono } from "hono";
import type { AppEnv } from "./auth-middleware.js";
import { logger } from "./logger.js";

const here = dirname(fileURLToPath(import.meta.url));
const MODULES_DIR = join(here, "modules");

/** A module's `routes.ts` must `export default` a Hono router. */
interface RouteModule {
  default: Hono<AppEnv>;
}

function isRouteModule(mod: unknown): mod is RouteModule {
  return typeof mod === "object" && mod !== null && "default" in mod;
}

/**
 * Mount every module under /<name>. Both `routes.ts` (tsx/dev) and `routes.js`
 * (compiled) are supported; the matching extension is resolved at runtime.
 */
export async function loadModules(app: Hono<AppEnv>): Promise<string[]> {
  const log = logger();
  const mounted: string[] = [];

  let entries;
  try {
    entries = await readdir(MODULES_DIR, { withFileTypes: true });
  } catch {
    log.warn("modules directory not found; no API modules mounted", { dir: MODULES_DIR });
    return mounted;
  }

  for (const entry of entries) {
    if (!entry.isDirectory()) continue;
    const name = entry.name;
    const routeFile = await findRouteFile(name);
    if (!routeFile) continue;

    const mod: unknown = await import(routeFile);
    if (!isRouteModule(mod)) {
      log.error("module has no default-exported router; skipping", { module: name });
      continue;
    }
    app.route(`/${name}`, mod.default);
    mounted.push(name);
    log.info("mounted API module", { module: name, mount: `/${name}` });
  }

  return mounted.sort();
}

async function findRouteFile(moduleName: string): Promise<string | null> {
  const dir = join(MODULES_DIR, moduleName);
  let files;
  try {
    files = await readdir(dir);
  } catch {
    return null;
  }
  for (const candidate of ["routes.js", "routes.ts"]) {
    if (files.includes(candidate)) return join(dir, candidate);
  }
  return null;
}
