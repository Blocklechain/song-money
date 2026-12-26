import { Card, CardBody, CardHeader } from "@/components/ui";
import styles from "./campaigns.module.css";

/**
 * Read view of the campaign-specific leaderboard (SPEC §11 Advanced Console).
 *
 * Campaign rankings are SERVER-computed from accepted, validated gameplay (SPEC
 * §16) and exposed over a dedicated public read endpoint
 * (`GET /campaigns/:id/leaderboard`). That endpoint is a documented
 * rootLevelNeed — it is NOT yet mounted on `services/api` (the Godot client
 * serves bundled fixtures until it lands; see docs/CAMPAIGNS_CLIENT.md). Rather
 * than fake a call to a route that does not exist, this panel states plainly
 * what will appear here once the endpoint is wired (SPEC §24: never silently
 * substitute mock functionality).
 */
export function CampaignLeaderboardPanel({ published }: { published: boolean }) {
  return (
    <Card>
      <CardHeader
        title="Campaign leaderboard"
        subtitle="Server-computed rankings from validated plays across this campaign's tracks."
      />
      <CardBody>
        <div className={styles.notice} data-testid="campaign-leaderboard">
          {published
            ? "Rankings will populate here from accepted, server-validated gameplay (SPEC §16). The read endpoint GET /campaigns/:id/leaderboard is pending — see rootLevelNeeds."
            : "Publish or schedule this campaign to start collecting ranked plays. The leaderboard is populated by the server from validated gameplay — never from the client."}
        </div>
      </CardBody>
    </Card>
  );
}
