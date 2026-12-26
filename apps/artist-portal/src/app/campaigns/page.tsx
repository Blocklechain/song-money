import { CampaignsList } from "./_components/CampaignsList";

export const metadata = { title: "Campaigns" };

/**
 * Campaigns index (SPEC §11): the artist's campaigns with server-derived status
 * chips, plus entry points to the Quick maker and Advanced console.
 */
export default function CampaignsPage() {
  return <CampaignsList />;
}
