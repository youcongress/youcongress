# YouCongress privacy operations and open decisions

Owner: Hector Perez Arenas. Contact: support@youcongress.org. Updated: 2026-12-04.

The technical controls below are part of remediation, not a completed GDPR sign-off. The controller must resolve the open decisions and verify provider settings before making a compliance claim. Keep completed request logs, contracts, incident evidence and identifiable assessment records in restricted storage, not this public repository.

## Implemented controls

- Council evaluation and discovery exclude votes without public comments or sources. Migration `20261204120000` invalidates old decisions and queues rebuilding. The deployment of commit `448e8097` succeeded; production exposure and completion of the queued rebuild still need checking.
- Private Reconsider submissions do not change existing public votes or comments. Response removal leaves those public records unchanged.
- YouTube players load only on request and can be unloaded. This does not control Google's subsequent processing or remove data it has already received.
- Phoenix filters parameter values. AppSignal configuration disables automatic form parameters, sessions and request headers. OAuth callbacks no longer log state values or raw provider errors. This is not a guarantee that every exception, URL, infrastructure log or provider record is free of personal data.
- Settings offers an authenticated, non-cacheable account-data JSON download. It excludes credentials and other accounts' private records. It is not a complete subject-access response: provider records, support correspondence, verification activity and other applicable records must also be assessed.
- Newsletter consent records, optional Amplitude consent, seven-day rate-limit pruning and 24-hour pending-action expiry already exist. Verify the production jobs and provider settings separately.

## Decisions required from the controller

1. Confirm the controller's country of establishment, operating purposes and Open Source Collective's actual contractual role. Fiscal sponsorship alone is not a GDPR exemption.
2. Select and document an Article 6 basis and applicable Article 9 condition for votes, Reconsider responses, Council choices and inferred positions. If Spanish law applies, assess the restriction on consent where the principal purpose is identifying ideology or other listed characteristics. Do not treat a checkbox as resolving that question. [Spanish law, Article 9](https://www.boe.es/buscar/act.php?id=BOE-A-2018-16673#a9)
3. Decide whether to retain Amplitude and whether minors may participate. Verify applicable age and parental-consent requirements before changing eligibility; an age checkbox alone does not establish compliance.
4. Approve treatment of legacy private choices without recorded consent. Do not infer consent from continued use or silently bulk-delete existing choices. The proposed approach is to suspend use pending a valid choice, with any deletion deadline explicitly approved.
5. Confirm the support mailbox owner, request-handling capacity, production access, provider agreements and actual deletion, backup and log-retention arrangements.

If consent is selected, implement a clearly scoped first-use choice, refusal without losing unrelated browsing/account functions, a minimal record of the statement/version and time accepted, and comparably easy online withdrawal. Cover guest drafts, registration, OAuth, APIs and resumed pending actions before processing starts. Separate optional analytics, newsletters and deliberate public publication. Existing data requires its own remediation decision; fresh consent cannot retrospectively cure unlawful processing. [EDPB consent guidance](https://www.edpb.europa.eu/system/files/documents/files/file1/edpb_guidelines_202005_consent_en.pdf)

## Processing register to complete

All rows concern YouCongress processing under the controller above. Record the approved basis, necessity, recipients, locations, safeguards, retention criteria and accountable operator for each activity. A compact maintained register is sufficient; merely filling in this table does not establish that controls operate. [EDPB compliance guide](https://www.edpb.europa.eu/sme/be-compliant/be-compliant_en)

| Activity | Data and source | Purpose and basis to validate | Retention and remaining evidence |
| --- | --- | --- | --- |
| Accounts and authentication | User-supplied email, optional phone, profile, login identifiers; Google/X where chosen | Requested account service and security; allocate contract and legitimate-interest purposes precisely | Account lifecycle, unused accounts, login tokens, provider records and deletion process |
| Participation | User votes, before/after answers, Councils, private lists, delegated decisions | Requested participation and aggregation; Article 6 and Article 9 decision outstanding | Valid consent/basis, legacy choices, withdrawal and deletion across caches and response snapshots |
| Public source records | Author profiles, quotations, source URLs/dates, inferred statement positions | Verifiable public debate; legitimate-interest balancing plus a valid special-category condition where needed | Relevance review, accuracy, notices, corrections and objections; distinguish publicly expressed facts from new inferences |
| Support and security | Contact messages, requests, rate-limit hashes, operational events | Support, abuse prevention, security and applicable legal obligations | Rate-limit identifiers: seven days; other log, support and incident retention requires actual settings and justification |
| Audience measurement | Plausible page/connection data; Amplitude account-linked events if enabled and accepted | Limited audience measurement; optional product analytics requires its own choice | Deployed configuration, provider retention, no sensitive event properties and working withdrawal |
| Newsletters | Email, subscription choice, consent records and Substack engagement data | Subscription consent | Unsubscribe propagation, deletion and justified retention of minimal consent evidence |

## Provider verification

For each active provider, retain the applicable agreement, service/configuration, processing role, locations, subprocessors, transfer mechanism where needed, access controls and retention/deletion evidence. A public vendor policy is not proof that the required account-specific arrangements are in place.

Review Fly.io and the database/backup service, AppSignal, Plausible, Amplitude if retained, Cloudflare Turnstile, SendGrid, Twilio, OpenAI and Substack. Assess optional Google/X sign-in and YouTube separately where they act for their own purposes. Confirm whether Open Source Collective receives website-user data at all; do not assume it does because it is the fiscal sponsor.

Check runtime overrides of diagnostic settings, URL/token logging, telemetry queues, administrative access and restore procedures. Choose justified maximum log and backup periods, configure them in each service, test expiry and record evidence before publishing numerical promises. Ensure a restore does not silently resurrect data that should remain erased.

## Rights request procedure

1. Log the request privately with its received date, scope, owner and calendar-month response deadline. Monitor the support mailbox. Request only proportionate identity evidence; do not routinely request identity documents.
2. Determine which rights and records apply. Use the account download as one input, not the entire access response. Include relevant provider data and other records, while protecting third parties' rights and secrets.
3. For correction, restriction, objection, erasure or withdrawal, identify account records, author/profile links, opinions, votes, Reconsider snapshots, Council lists/decisions, queued jobs, newsletter systems and backups. Do not delete all content about an author merely because an account is closed: separately assess independently sourced public records and any lawful exceptions.
4. Perform approved changes, invalidate derived data, propagate applicable requests to providers and test that removed choices cannot reappear through response rollback or a restore. Retain only justified evidence and any specifically applicable legal-hold records.
5. Respond normally within one calendar month. If a lawful extension is needed, explain it within that first month. Record completion, any refusal/exception with reasons and complaint rights. Do not mark the request complete before the actual actions are verified.

This procedure still needs an assigned operator and an end-to-end deletion/access rehearsal. The email link and download endpoint alone do not complete these obligations.

## Public author notices and accuracy

For each author or justified group, record the source categories, purposes, Article 6 basis, special-category condition, contact availability, applicable notice deadline and either delivery evidence or a documented exception assessment. A verified quote does not automatically justify an ideological profile or extrapolated position.

Without an applicable exception, provide the Article 14 information within one month or by the first communication/disclosure where that is earlier. A routine new quote does not require repeating an already adequate notice for unchanged processing. Public availability alone does not waive notice. [European Commission guidance](https://commission.europa.eu/law/law-topic/data-protection/information-business-and-organisations/obligations_en)

Assess disproportionate effort against the effects on the people concerned, including sensitive inferences, not just the size of the dataset. Record the affected group, available contacts, realistic effort, expectations, risks, safeguards, decision and review trigger. A public notice supports an applicable exception; it does not create one. Use accurate attribution, source links, clearly labelled inference and effective correction/objection channels.

An individual notice can be short: identify YouCongress and the controller, explain why the person's public statements are represented and where they came from, link the full policy, and give the rights contact. Do not bundle this required information with marketing or send notices before the legal basis and policy are settled.

## Impact assessment and incident response

Screening identifies potentially sensitive opinions, automated position inference, indirect collection and a demonstrated privacy-boundary defect. Complete an impact assessment covering necessity, proportionality, the actual audience/scale, vulnerable people, inference accuracy, unauthorised disclosure, reidentification from small or changing aggregates, retention and provider access. Assess whether a DPO is required from the actual activities and scale. Do not mark the assessment approved until remaining high risks have been addressed; unresolved high residual risk may require supervisory-authority consultation. [AEPD impact-assessment criteria](https://www.aepd.es/documento/listas-dpia-es-35-4.pdf)

For the Council issue, privately establish the affected deployment period, potential data subjects, actual disclosures where determinable, timestamp of awareness, containment and cache-rebuild completion. Preserve relevant evidence securely and minimise access. A successful deployment is not proof that nobody was affected.

Document any personal-data breach and assess its risks promptly. Notify the authority within 72 hours of awareness when required, unless the breach is unlikely to create risk; communicate to affected people without undue delay where likely high risk requires it. Record the reasons for any non-notification. Do not wait for a perfect investigation before assessing the deadline. No incident notification or outreach has been sent by this remediation work. [EDPB breach guidance](https://www.edpb.europa.eu/sme/assess-the-risks/data-breaches_en)

## Completion evidence

Before a compliance claim, retain: the controller's approved processing/basis decisions; operating consent and withdrawal controls where applicable; legacy-data resolution; author notices or defensible exceptions; provider and transfer records; verified retention and restore handling; a completed rights-request rehearsal; the approved risk assessment and any required consultations; and incident decisions. Keep the public policy aligned with these facts and review it when the processing changes.
