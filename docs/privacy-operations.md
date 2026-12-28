# YouCongress privacy operations and open decisions

Owner: Hector Perez Arenas, Madrid, Spain. Contact: support@youcongress.org, monitored by Hector. Updated: 2026-12-04.

The technical controls below are part of remediation, not a completed GDPR sign-off. The controller must resolve the open decisions and verify provider settings before making a compliance claim. Keep completed request logs, contracts, incident evidence and identifiable assessment records in restricted storage, not this public repository.

See the [guest Reconsider privacy review](reconsider-privacy.md) for the proposed automatic guest flow, retention and remaining decisions.

## Implemented controls

- Council evaluation and discovery exclude votes without public comments or sources. Migration `20261204120000` invalidates old decisions and queues rebuilding. The deployment of commit `448e8097` succeeded. Hector reports that the earlier issue exposed no data; this is a controller report, not an independent production audit. Completion of the queued rebuild has not been independently verified.
- Private Reconsider submissions do not change existing public votes or comments. Response removal leaves those public records unchanged.
- Reconsider thumbnail previews are fetched by the server and served from YouCongress without forwarding visitor headers. YouTube players load only on request and can be unloaded. This does not control Google's subsequent processing or remove data it has already received.
- Phoenix filters parameter values. AppSignal configuration disables automatic form parameters, sessions and request headers. OAuth callbacks no longer log state values or raw provider errors. This is not a guarantee that every exception, URL, infrastructure log or provider record is free of personal data.
- Settings offers an authenticated, non-cacheable account-data JSON download. It excludes credentials and other accounts' private records. It is not a complete subject-access response: provider records, support correspondence, verification activity and other applicable records must also be assessed.
- Amplitude delivery and enqueueing are retired, including old queued events. Its banner is removed and old preference cookies are expired. Hector reports requesting deletion of the organization and all its data; completion and any residual retention still need confirmation.
- Account participation requires a one-time 18-or-over self-declaration, checked for browser/LiveView access and API keys. Pending actions are not applied before age and email confirmation. The record is a timestamp, not a birth date or identity check; it is not special-category consent. Existing choices have not been quarantined or deleted.
- Newsletter consent records, seven-day rate-limit pruning and 24-hour pending-action expiry already exist. Verify the production jobs and provider settings separately.

## Confirmed decisions and remaining approvals

Hector confirmed operation from Madrid, user-chosen participation rather than ideological classification or advertising targeting, Amplitude removal, adults-only participation, and his ownership of the support mailbox. He specified one month for backup/log retention. This is the retention policy to verify against deployed settings, not evidence that every provider or exported copy already follows it.

1. Select and document an Article 6 basis and applicable Article 9 condition for votes, Reconsider responses, Council choices and inferred positions. Spanish law restricts consent alone where the principal purpose is identifying ideology or other listed characteristics. The stated participation purpose matters, but actual inferred-position features also require assessment; an age declaration or checkbox does not resolve this question. [Spanish law, Article 9](https://www.boe.es/buscar/act.php?id=BOE-A-2018-16673#a9)
2. Resolve legacy private choices only after reviewing the previous notices, actions and available consent evidence. A missing database consent field is not itself proof that no lawful basis existed. If the basis cannot be substantiated, a proposed suspension would stop using affected choices for results, inference and recommendations while the person makes a fresh choice. It would not publish anything, close the account, or automatically delete choices. No such suspension or bulk deletion is approved yet.
3. If a temporary hold is appropriate, document its lawful basis, restricted access and short deadline: storage is still processing. Thirty days was a proposed grace period, not a GDPR requirement. Continued silence is not consent, and fresh consent cannot cure past unlawful processing.
4. Verify provider agreements, production settings, backup/export/log expiry, restore handling and the actual Open Source Collective agreement. Confirm whether its role goes beyond fiscal sponsorship. An age self-declaration is a proportionate initial eligibility control, not a guarantee of users' ages; handle reports of underage accounts promptly.

If consent is selected, implement a clearly scoped first-use choice, refusal without losing unrelated browsing/account functions, a minimal record of the statement/version and time accepted, and comparably easy online withdrawal. Cover guest drafts, registration, OAuth, APIs and resumed pending actions before processing starts. Separate optional analytics, newsletters and deliberate public publication. Existing data requires its own remediation decision; fresh consent cannot retrospectively cure unlawful processing. [EDPB consent guidance](https://www.edpb.europa.eu/system/files/documents/files/file1/edpb_guidelines_202005_consent_en.pdf)

## Processing register to complete

All rows concern YouCongress processing under the controller above. Record the approved basis, necessity, recipients, locations, safeguards, retention criteria and accountable operator for each activity. A compact maintained register is sufficient; merely filling in this table does not establish that controls operate. [EDPB compliance guide](https://www.edpb.europa.eu/sme/be-compliant/be-compliant_en)

| Activity | Data and source | Purpose and basis to validate | Retention and remaining evidence |
| --- | --- | --- | --- |
| Accounts and authentication | User-supplied email, optional phone, profile, login identifiers and timestamp of 18-or-over declaration; Google/X where chosen | Requested account service, eligibility and security; allocate contract and legitimate-interest purposes precisely | Account lifecycle, unused accounts, login tokens, provider records and deletion process |
| Participation | User votes, before/after answers, Councils, private lists, delegated decisions | Requested participation and aggregation; Article 6 and Article 9 decision outstanding | Valid consent/basis, legacy choices, withdrawal and deletion across caches and response snapshots |
| Public source records | Author profiles, quotations, source URLs/dates, inferred statement positions | Verifiable public debate; legitimate-interest balancing plus a valid special-category condition where needed | Relevance review, accuracy, notices, corrections and objections; distinguish publicly expressed facts from new inferences |
| Support and security | Contact messages, requests, rate-limit hashes, operational events | Support, abuse prevention, security and applicable legal obligations | Rate-limit identifiers: seven days; other log, support and incident retention requires actual settings and justification |
| Audience measurement | Plausible page/connection data and [engagement event names](engaged-visits.md), plus historical Amplitude records | Limited audience measurement | Check Plausible configuration, provider retention and URL/event properties for sensitive information. Resolve historical Amplitude data. |
| Newsletters | Email, subscription choice, consent records and Substack engagement data | Subscription consent | Unsubscribe propagation, deletion and justified retention of minimal consent evidence |

## Provider verification

For each active provider, retain the applicable agreement, service/configuration, processing role, locations, subprocessors, transfer mechanism where needed, access controls and retention/deletion evidence. A public vendor policy is not proof that the required account-specific arrangements are in place.

The confirmed infrastructure is Render PostgreSQL, Fly.io application hosting and Redis, and AppSignal monitoring/logs. Public agreements and the account evidence needed are:

| Provider | Public terms and agreement route | Account evidence to retain privately |
| --- | --- | --- |
| Render | [DPA](https://render.com/dpa), incorporated in its [published terms](https://render.com/terms) | Applicable accepted agreement, customer identity, database region/plan, Recovery settings and any downloaded or independently scheduled backups |
| Fly.io | [Compliance documents](https://fly.io/documents): the pre-signed DPA becomes active when signed by the customer | Executed copy, customer identity, deployed app/Redis regions and snapshot retention; confirm whether Redis is self-managed or a separately contracted service |
| AppSignal | [Security and DPA signing](https://www.appsignal.com/security): sign through the account | Executed copy, organization identity, log and sample retention, archived/exported logs and parameter/session/header configuration |

A separate hand-signed Render document is not automatically needed if the applicable DPA is already incorporated into the accepted contract. Public terms cannot establish who accepted an agreement or which settings this account uses. Keep only the relevant signed copies and settings evidence; redact credentials and end-user data before sharing.

Check contractual data-type restrictions too. Render's terms define restricted sensitive data; its DPA does not override all service restrictions. Confirm that the applicable agreement permits the planned political-opinion data if its scope is unclear, without assuming that all Article 9 data is either permitted or prohibited by that definition.

Render documents a three- or seven-day recovery window by plan and seven-day logical-export retention; downloaded copies have a separate lifecycle. Shorter periods need not be extended to meet a one-month maximum. [Render backup documentation](https://render.com/docs/postgresql-backups)

Fly.io describes US processing for platform logs and volume snapshots even when the app is deployed in Europe, and residual backup retention after termination can exceed one month. Verify the applicable arrangement before promising a universal one-month erasure period. The repository's primary app region is Frankfurt; this does not prove that all processing is confined to the EU. [Fly.io security and compliance details](https://fly.io/legal/security-questionnaire/)

Also review Plausible, Cloudflare Turnstile, SendGrid, Twilio, OpenAI and Substack, and arrange deletion/retention handling for historical Amplitude data. Assess optional Google/X sign-in and YouTube separately where they act for their own purposes. Confirm whether Open Source Collective receives website-user data at all; do not assume it does because it is the fiscal sponsor.

### Amplitude deletion status

On 2026-12-04, Hector reported that he had requested deletion of the YouCongress Amplitude organization and all its data. He expects the request to enter the Monday, 2026-12-07 batch. Status: requested, awaiting provider completion confirmation; no completion email or account-level deletion evidence has been reviewed here.

Amplitude's published process schedules organization-deletion requests for the first Monday of each month, or the following Tuesday if that Monday is a holiday. It states that full deletion can take up to two weeks after the request is actioned. The expected batch date is therefore not a confirmed erasure date. Keep the request and completion confirmation privately, clarify any residual backup retention, and check for separately retained exports or downstream copies before closing this item. [Amplitude organization-deletion guidance](https://gethelp.amplitude.com/hc/en-us/articles/26882021851163-FAQ-Organization-Account-GDPR-Deletion)

### Retention verification

Check runtime overrides of diagnostic settings, URL/token logging, telemetry queues, administrative access and restore procedures. Choose justified maximum log and backup periods, configure them in each service, test expiry and record evidence before publishing numerical promises. Ensure a restore does not silently resurrect data that should remain erased.

## Rights request procedure

1. Log the request privately with its received date, scope, owner and calendar-month response deadline. Monitor the support mailbox. Request only proportionate identity evidence; do not routinely request identity documents.
2. Determine which rights and records apply. Use the account download as one input, not the entire access response. Include relevant provider data and other records, while protecting third parties' rights and secrets.
3. For correction, restriction, objection, erasure or withdrawal, identify account records, author/profile links, opinions, votes, Reconsider snapshots, Council lists/decisions, queued jobs, newsletter systems and backups. Do not delete all content about an author merely because an account is closed: separately assess independently sourced public records and any lawful exceptions.
4. Perform approved changes, invalidate derived data, propagate applicable requests to providers and test that removed choices cannot reappear through response rollback or a restore. Retain only justified evidence and any specifically applicable legal-hold records.
5. Respond normally within one calendar month. If a lawful extension is needed, explain it within that first month. Record completion, any refusal/exception with reasons and complaint rights. Do not mark the request complete before the actual actions are verified.

Hector owns this procedure and monitors the mailbox. An end-to-end deletion/access rehearsal is still required. The email link and download endpoint alone do not complete these obligations.

## Public author notices and accuracy

For each author or justified group, record the source categories, purposes, Article 6 basis, special-category condition, contact availability, applicable notice deadline and either delivery evidence or a documented exception assessment. A verified quote does not automatically justify an ideological profile or extrapolated position.

Without an applicable exception, provide the Article 14 information within one month or by the first communication/disclosure where that is earlier. A routine new quote does not require repeating an already adequate notice for unchanged processing. Public availability alone does not waive notice. [European Commission guidance](https://commission.europa.eu/law/law-topic/data-protection/information-business-and-organisations/obligations_en)

Assess disproportionate effort against the effects on the people concerned, including sensitive inferences, not just the size of the dataset. Record the affected group, available contacts, realistic effort, expectations, risks, safeguards, decision and review trigger. A public notice supports an applicable exception; it does not create one. Use accurate attribution, source links, clearly labelled inference and effective correction/objection channels.

An individual notice can be short: identify YouCongress and the controller, explain why the person's public statements are represented and where they came from, link the full policy, and give the rights contact. Do not bundle this required information with marketing or send notices before the legal basis and policy are settled.

### Author-contact effort: preliminary assessment

Hector reports that YouCongress holds quotations from many authors and that usable ways to contact them are often difficult to find. Locating and checking contact routes individually across that collection would require substantial effort. A publicly accessible social-media post does not necessarily provide a usable email address or messaging route. This records the controller's operational account; it is not a measured author count, contact audit or completed exemption decision.

These circumstances support assessing the impossibility/disproportionate-effort exception in Article 14(5)(b), particularly for authors without a readily usable contact route. They do not establish a blanket exception for every quoted author. The assessment must balance contact effort against the effects on authors, including misattribution, sensitive political-opinion data and inferred positions. A public post does not by itself waive notice or authorize every subsequent use. [GDPR, Article 14(5)(b) and recital 62](https://eur-lex.europa.eu/eli/reg/2016/679/)

To reach a proportionate, documented decision:

- Define the affected author group. Record an approximate count and a limited representative check of contact availability and time needed to locate and verify a route, rather than inventing estimates or assuming nobody is reachable. Keep identifiable examples privately.
- Distinguish readily reachable authors from those without a usable route. Give individual notice where required and feasible; do not rely on the collection's overall size to skip easy notifications.
- For any group covered by a justified exception, make the full author privacy information publicly accessible, explain sources and uses, retain source links and accurate attribution, distinguish inference from direct quotations, and provide effective correction, objection and erasure-request handling through support@youcongress.org.
- Record Hector's decision, reasons and safeguards. Reassess when contact availability, processing purposes, inference features or risks materially change, or an author raises a relevant concern.

Current conclusion: the reported scale and contact difficulties justify assessing this exception, but the available evidence does not yet establish its scope. Neither this note nor an FAQ entry alone replaces required individual notice. An exception to notice would not remove the need for a lawful basis and an applicable special-category condition.

## Impact assessment and incident response

Screening identifies potentially sensitive opinions, automated position inference, indirect collection and a demonstrated privacy-boundary defect. Complete an impact assessment covering necessity, proportionality, the actual audience/scale, vulnerable people, inference accuracy, unauthorised disclosure, reidentification from small or changing aggregates, retention and provider access. Assess whether a DPO is required from the actual activities and scale. Do not mark the assessment approved until remaining high risks have been addressed; unresolved high residual risk may require supervisory-authority consultation. [AEPD impact-assessment criteria](https://www.aepd.es/documento/listas-dpia-es-35-4.pdf)

For the Council issue, Hector confirmed on 2026-12-04 that nothing was exposed. On that reported basis, treat it as a corrected vulnerability rather than a known disclosure incident. Retain a short private note explaining how that conclusion was reached and the fix/rebuild checks. A vulnerability alone does not require breach notification; reassess if evidence of unauthorized access, disclosure, alteration, loss or other personal-data compromise emerges. This record does not claim an independent production investigation.

Document any personal-data breach and assess its risks promptly. Notify the authority within 72 hours of awareness when required, unless the breach is unlikely to create risk; communicate to affected people without undue delay where likely high risk requires it. Record the reasons for any non-notification. Do not wait for a perfect investigation before assessing the deadline. No incident notification or outreach has been sent by this remediation work. [EDPB breach guidance](https://www.edpb.europa.eu/sme/assess-the-risks/data-breaches_en)

## Completion evidence

Before a compliance claim, retain: the controller's approved processing/basis decisions; operating consent and withdrawal controls where applicable; legacy-data resolution; author notices or defensible exceptions; provider and transfer records; verified retention and restore handling; a completed rights-request rehearsal; the approved risk assessment and any required consultations; and incident decisions. Keep the public policy aligned with these facts and review it when the processing changes.
