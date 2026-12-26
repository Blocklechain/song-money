<!--
  song.money Rhythm — UGC Guidelines (Phase-7 Legal/Policy build).
  DRAFT — REVIEW WITH COUNSEL BEFORE SUBMISSION OR PUBLICATION.
  Describes REAL, implemented controls, verified against the codebase:
    * reports, moderation_actions, user_blocks        (migration 0005)
    * copyright_requests                               (SPEC §19)
    * song_rights_attestations (owns_rights/authorized_to_publish/accepts_terms,
      terms_version, ip_address, user_agent)           (migration 0001)
    * moderation_takedown() RPC + reports target 'user' (migration 0010)
  {{double braces}} = owner-provided.
-->

# User-Generated Content Guidelines — song.money Rhythm

> **DRAFT — review with counsel before submission.** These Guidelines are part of
> the [Terms of Service](./TERMS_OF_SERVICE.md). They satisfy the user-content
> safety requirements of Apple App Review Guideline 1.2: a method to filter
> objectionable content, a way to report it with a response path, the ability to
> block abusive users, and published contact information.

## 0. Zero tolerance

**There is zero tolerance for objectionable content and for abusive users.** We
remove objectionable content and eject abusive users, and we aim to act on
reported objectionable content **within 24 hours**.

## 1. Who can upload & rights attestation

Only accounts with artist capabilities can upload. Before a song is published,
the artist must attest, in a record we store, that they:
- **own the rights** to the master recording and artwork, **or are authorized**
  to publish them, and
- **accept the then-current terms** (the accepted terms version is recorded).

We record each attestation together with the IP address and browser/user-agent of
the request as evidence (see Privacy Policy §2d). **A checkbox alone does not
establish ownership or satisfy all legal requirements** — we may require more, and
a false attestation is grounds for removal and suspension.

## 2. Prohibited content

Do not upload, publish, or post:
- audio or artwork you do not own or are not authorized to publish (infringement);
- **any audio taken, ripped, extracted, or imported from a streaming service** —
  playable audio must be your own master (see §3);
- content that is hateful, harassing, or that attacks or demeans people based on
  protected characteristics;
- sexual content involving minors or any child sexual abuse material — this is
  reported to authorities as required by law;
- pornographic or gratuitously violent content, or content promoting illegal acts;
- content that impersonates another person or brand, is deceptive, or is spam;
- malware, or metadata/links used to harm, defraud, or mislead users.

## 3. Audio ownership (hard rule)

Playable audio in song.money Rhythm **always** comes from the artist's directly
uploaded master recording. Spotify and SoundCloud links are for **discovery only**
and open the third party's own page. We do not use any Spotify/SoundCloud API,
OAuth, or credentials, and we never download, extract, scrape, or import playable
audio from any streaming service.

## 4. Reporting objectionable content

Any user can report a song, artist, campaign, or user from within the app and
portal. A report records the target, a reason (copyright, inappropriate content,
spam, impersonation, or other) and optional details, and enters our moderation
queue. **We aim to review and act on reported objectionable content within 24
hours.** Outcomes include removing or unpublishing content, hiding a campaign,
suspending or terminating the responsible account, or dismissing a report that
does not violate these Guidelines. We will not retaliate against good-faith
reports.

## 5. Blocking abusive users

You can block another user. Blocking hides that user's content and interactions
from you. Blocks are per-account and take effect immediately.

## 6. Admin moderation & enforcement

Trained administrators use a protected moderation console to review reports,
unpublish or remove songs, hide or restore campaigns, suspend artists, and
**restore content removed in error**. Every moderation action writes an immutable
audit record (actor, action, target, linked report, and notes), and the
authoritative content-state change and the audit entry are committed together in a
single transaction so enforcement is consistent and reviewable. Repeat or severe
violations lead to account termination.

## 7. Copyright takedown (DMCA-style)

If you believe content on the Service infringes your copyright, send a notice to
our designated agent at `{{COPYRIGHT_AGENT_ADDRESS}}` including: identification of
the work; identification of the allegedly infringing material and where it is on
the Service; your contact information; a statement of good-faith belief that the
use is unauthorized; a statement, under penalty of perjury, that the information is
accurate and that you are the owner or authorized to act; and your signature. We
log the request, may remove or disable the material, and notify the uploader, who
may submit a counter-notice. We terminate the accounts of **repeat infringers**.
*(Owner/counsel: confirm the designated-agent registration and the exact
notice/counter-notice and repeat-infringer procedures for `{{GOVERNING_LAW}}`.)*

## 8. Contact

- Abuse / objectionable content & general moderation: `{{ABUSE_CONTACT_EMAIL}}`
- Copyright / takedown designated agent: `{{COPYRIGHT_AGENT_ADDRESS}}`
