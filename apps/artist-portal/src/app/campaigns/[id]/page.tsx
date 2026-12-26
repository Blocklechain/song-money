import { CampaignDetailView } from "../_components/CampaignDetailView";

export const metadata = { title: "Campaign" };

/**
 * One campaign — read view + lifecycle controls (SPEC §11). The effective status
 * and countdown come from the server; this screen only reflects them (SPEC §16).
 * In Next 15 route `params` is async.
 */
export default async function CampaignDetailPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  return <CampaignDetailView campaignId={id} />;
}
