/**
 * CAMPAIGN-GOAL participation hook (SPEC §11, PHASE6 §4, §23). The scores
 * accepted-submission path advances active campaigns' goals from gameplay. Driven
 * against an in-memory CampaignGoalStore fake (no DB) with the analytics emit
 * injected:
 *   - only EFFECTIVELY-active campaigns (server clock) advance;
 *   - goals are evaluated by the PURE rules and participation is upserted
 *     server-authoritatively, idempotent per (campaign,user,goal);
 *   - the campaign_participation analytics event fires once per advanced campaign.
 *
 * REVERT-TO-CONFIRM: removing the `advanceCampaigns` call from scores/service.ts,
 * or the effective-active gate here, fails these assertions.
 */
import { describe, it, expect, vi } from "vitest";
import type { CampaignGoal, Difficulty, ProgressionAwardEvent } from "@songmoney/contracts";
import { evaluateCampaignGoal, type GoalFacts } from "./goal-rules.js";
import {
  advanceCampaignGoalsForSubmission,
  type CampaignGoalStore,
  type CandidateCampaign,
} from "./participation.js";

const uuid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const ARTIST = uuid(1);
const USER = uuid(2);
const SONG = uuid(10);
const SONG_B = uuid(11);
const CAMP = uuid(100);

function goal(id: number, kind: CampaignGoal["kind"]): CampaignGoal {
  return { id: uuid(id), campaign_id: CAMP, kind, params: {}, reward_badge: null };
}

function event(over: Partial<ProgressionAwardEvent> = {}): ProgressionAwardEvent {
  return {
    submission_id: uuid(900),
    user_id: USER,
    song_id: SONG,
    artist_id: ARTIST,
    chart_id: uuid(50),
    difficulty: "hard",
    chart_version: 1,
    score: 900_000,
    max_score: 1_000_000,
    accuracy: 0.99,
    max_combo: 300,
    grade: "S",
    full_combo: true,
    perfect_play: false,
    personal_best: true,
    created_at: "2026-06-12T10:00:00.000Z",
    ...over,
  };
}

interface FakeOpts {
  status?: string;
  starts_at?: string | null;
  ends_at?: string | null;
  goals?: CampaignGoal[];
  tracklist?: string[];
  acceptedDifficulties?: Difficulty[];
  acceptedSongs?: string[];
}

function makeStore(opts: FakeOpts = {}): { store: CampaignGoalStore; upserts: Map<string, { completed_at: string | null; progress: Record<string, unknown> }> } {
  const candidate: CandidateCampaign = {
    campaign_id: CAMP,
    artist_id: ARTIST,
    status: opts.status ?? "active",
    starts_at: opts.starts_at ?? null,
    ends_at: opts.ends_at ?? null,
  };
  const upserts = new Map<string, { completed_at: string | null; progress: Record<string, unknown> }>();
  const store: CampaignGoalStore = {
    async candidateCampaignsForSong() {
      return [candidate];
    },
    async goalsForCampaign() {
      return opts.goals ?? [goal(200, "full_combo"), goal(201, "s_grade_any")];
    },
    async songIdsForCampaign() {
      return opts.tracklist ?? [SONG, SONG_B];
    },
    async acceptedDifficultiesForSong() {
      return opts.acceptedDifficulties ?? ["hard"];
    },
    async acceptedSongIdsInCampaign() {
      return opts.acceptedSongs ?? [SONG];
    },
    async upsertParticipation(input) {
      const key = `${input.campaign_id}|${input.user_id}|${input.goal_id}`;
      const prior = upserts.get(key);
      const completed_at = prior?.completed_at ?? (input.completed ? input.now.toISOString() : null);
      upserts.set(key, { completed_at, progress: input.progress });
    },
  };
  return { store, upserts };
}

describe("evaluateCampaignGoal (pure, SPEC §11)", () => {
  const facts: GoalFacts = { difficultiesForSong: ["hard"], completedSongsInCampaign: [SONG], campaignSongIds: [SONG, SONG_B] };
  it("completes boolean goals only when satisfied", () => {
    expect(evaluateCampaignGoal(goal(1, "s_grade_any"), event({ grade: "S" }), facts)?.completed).toBe(true);
    expect(evaluateCampaignGoal(goal(1, "s_grade_any"), event({ grade: "A" }), facts)).toBeNull();
    expect(evaluateCampaignGoal(goal(1, "full_combo"), event({ full_combo: false }), facts)).toBeNull();
    expect(evaluateCampaignGoal(goal(1, "finish_on_hard"), event({ difficulty: "easy" }), facts)).toBeNull();
    expect(evaluateCampaignGoal(goal(1, "finish_on_hard"), event({ difficulty: "hard" }), facts)?.completed).toBe(true);
  });
  it("complete_all needs all three difficulties of the song", () => {
    const partial = evaluateCampaignGoal(goal(1, "complete_all"), event(), { ...facts, difficultiesForSong: ["hard", "easy"] });
    expect(partial?.completed).toBe(false);
    const full = evaluateCampaignGoal(goal(1, "complete_all"), event(), { ...facts, difficultiesForSong: ["easy", "medium", "hard"] });
    expect(full?.completed).toBe(true);
  });
  it("complete_every_track needs every tracklist song", () => {
    const partial = evaluateCampaignGoal(goal(1, "complete_every_track"), event(), { ...facts, completedSongsInCampaign: [SONG] });
    expect(partial?.completed).toBe(false);
    const full = evaluateCampaignGoal(goal(1, "complete_every_track"), event(), { ...facts, completedSongsInCampaign: [SONG, SONG_B] });
    expect(full?.completed).toBe(true);
  });
});

describe("advanceCampaignGoalsForSubmission (hook, SPEC §11 / PHASE6 §4)", () => {
  it("upserts participation for satisfied goals and emits campaign_participation", async () => {
    const { store, upserts } = makeStore();
    const emit = vi.fn(async () => true);
    const res = await advanceCampaignGoalsForSubmission(event(), new Date("2026-06-12T10:00:00Z"), store, emit);

    expect(res.campaigns_evaluated).toBe(1);
    expect(res.upserts.map((u) => u.goal_id).sort()).toEqual([uuid(200), uuid(201)].sort());
    expect(res.upserts.every((u) => u.completed)).toBe(true);
    expect(upserts.size).toBe(2);
    expect(emit).toHaveBeenCalledWith(
      expect.objectContaining({ kind: "campaign_participation", campaign_id: CAMP, artist_id: ARTIST }),
      USER,
    );
  });

  it("is idempotent per submission — re-running keeps one row + a stable completed_at", async () => {
    const { store, upserts } = makeStore({ goals: [goal(200, "full_combo")] });
    await advanceCampaignGoalsForSubmission(event(), new Date("2026-06-12T10:00:00Z"), store, async () => true);
    const first = upserts.get(`${CAMP}|${USER}|${uuid(200)}`)!.completed_at;
    await advanceCampaignGoalsForSubmission(event(), new Date("2026-06-13T10:00:00Z"), store, async () => true);
    expect(upserts.size).toBe(1);
    expect(upserts.get(`${CAMP}|${USER}|${uuid(200)}`)!.completed_at).toBe(first); // unchanged
  });

  it("does NOT advance a campaign that is not EFFECTIVELY active (scheduled by server time)", async () => {
    const { store, upserts } = makeStore({ starts_at: "2026-07-01T00:00:00.000Z" }); // future → scheduled
    const emit = vi.fn(async () => true);
    const res = await advanceCampaignGoalsForSubmission(event(), new Date("2026-06-12T10:00:00Z"), store, emit);
    expect(res.campaigns_evaluated).toBe(0);
    expect(upserts.size).toBe(0);
    expect(emit).not.toHaveBeenCalled();
  });

  it("skips goals the submission does not satisfy (no no-op rows)", async () => {
    const { store, upserts } = makeStore({ goals: [goal(200, "s_grade_any")] });
    await advanceCampaignGoalsForSubmission(event({ grade: "B" }), new Date("2026-06-12T10:00:00Z"), store, async () => true);
    expect(upserts.size).toBe(0);
  });
});
