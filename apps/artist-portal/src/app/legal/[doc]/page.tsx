import { readFileSync } from "node:fs";
import { join } from "node:path";
import { notFound } from "next/navigation";

/**
 * Legal / policy pages (SPEC §15, Apple Guideline 1.2 + 5.1.1). The authored
 * policies are the single source of truth in the repo's docs/legal/*.md; these
 * routes render them in-app so the signup consent gate, the account screens,
 * and App Review all have reachable Terms / Privacy / EULA / UGC pages.
 *
 * Content is intentionally read from docs/legal at render time (no duplication).
 * A production deploy must include that directory, or set LEGAL_DIR to its path
 * (documented in infrastructure/PROVISIONING.md).
 */

const DOCS: Record<string, { file: string; title: string }> = {
  terms: { file: "TERMS_OF_SERVICE.md", title: "Terms of Service" },
  privacy: { file: "PRIVACY_POLICY.md", title: "Privacy Policy" },
  eula: { file: "EULA.md", title: "End User License Agreement" },
  guidelines: { file: "UGC_GUIDELINES.md", title: "Community & Content Guidelines" },
};

export function generateStaticParams() {
  return Object.keys(DOCS).map((doc) => ({ doc }));
}

function legalDir(): string {
  return process.env.LEGAL_DIR ?? join(process.cwd(), "..", "..", "docs", "legal");
}

export default async function LegalPage({ params }: { params: Promise<{ doc: string }> }) {
  const { doc } = await params;
  const entry = DOCS[doc];
  if (!entry) notFound();

  let body: string;
  try {
    body = readFileSync(join(legalDir(), entry.file), "utf8");
  } catch {
    notFound();
  }

  return (
    <article className="legal-doc">
      <h1>{entry.title}</h1>
      <pre className="legal-doc__body">{body}</pre>
    </article>
  );
}
